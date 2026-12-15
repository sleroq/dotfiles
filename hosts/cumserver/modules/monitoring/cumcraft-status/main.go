package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"math"
	"os"
	"slices"
	"strings"
	"time"
)

const (
	file    = "data.json"
	day     = 86400
	metrics = `sum by (__name__, world) (
  {` + target + `,__name__=~"up|minecraft_tps|minecraft_players_online|minecraft_loaded_chunks"}
  or minecraft_mspt{` + target + `,type="mean"}
 ) or on (__name__) sum by (__name__) (minecraft_entities{` + target + `})`
	creatures = `cow|sheep|pig|chicken|villager|zombie|skeleton|spider|creeper|bat|bee|enderman|squid|cod|horse|wolf`
)

type worlds[T any] struct {
	Overworld T `json:"overworld"`
	Nether    T `json:"the_nether"`
	End       T `json:"the_end"`
}

type readings[T any] struct {
	Up       T `json:"up"`
	Players  T `json:"players"`
	TPS      T `json:"tps"`
	MSPT     T `json:"mspt"`
	Entities T `json:"entities"`
	worlds[T]
}

type point struct {
	readings[*float64]
	Dimensions worlds[*float64] `json:"dimensions"`
}

type history struct {
	Start int64 `json:"start"`
	Step  int64 `json:"step"`
	readings[[]*float64]
}

type calendar struct {
	Start int64      `json:"start"`
	Hours []*float64 `json:"hours"`
}

type snapshot struct {
	Generated int64              `json:"generated"`
	Sampled   *float64           `json:"sampled"`
	Live      point              `json:"live"`
	Groups    map[string]float64 `json:"groups"`
	Mobs      map[string]float64 `json:"mobs"`
	Ranges    map[string]history `json:"ranges"`
	Daily     calendar           `json:"daily"`
}

func main() {
	if err := publish(); err != nil {
		log.Fatal(err)
	}
}

func publish() error {
	var previous snapshot
	data, err := os.ReadFile(file)
	if err == nil {
		if err := json.Unmarshal(data, &previous); err != nil {
			return err
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		return err
	}

	now := time.Now().Unix()
	next := snapshot{Ranges: make(map[string]history), Groups: make(map[string]float64), Mobs: make(map[string]float64)}
	for _, grid := range []struct {
		name           string
		duration, step int64
	}{
		{"1h", 3600, 30}, {"24h", day, 300}, {"7d", 7 * day, 900}, {"30d", 30 * day, 3600},
	} {
		h, err := previous.Ranges[grid.name].refresh(now, grid.duration, grid.step)
		if err != nil {
			return fmt.Errorf("%s: %w", grid.name, err)
		}
		next.Ranges[grid.name] = h
	}
	next.Daily, err = previous.Daily.refresh(now)
	if err != nil {
		return fmt.Errorf("daily activity: %w", err)
	}
	if err := next.live(time.Now().Unix()); err != nil {
		return fmt.Errorf("live: %w", err)
	}
	next.Generated = time.Now().Unix()
	data, err = json.Marshal(next)
	if err != nil {
		return err
	}
	if err := os.WriteFile("data.tmp", data, 0644); err != nil {
		return err
	}
	return os.Rename("data.tmp", file)
}

func (s *snapshot) live(now int64) error {
	rows, err := points(now, now, 30)
	if err != nil {
		return err
	}
	s.Live = rows[0]
	s.Sampled, err = scalar(`max(timestamp(up{`+target+`}))`, now)
	if err != nil || s.Live.Up == nil || *s.Live.Up != 1 {
		return err
	}

	if err := s.countGroups(now); err != nil {
		return err
	}
	return s.countMobs(now)
}

func (s *snapshot) countGroups(now int64) error {
	groups, err := query(`sum by (group) (minecraft_entities{`+target+`})`, now, now, 1, "45s")
	if err != nil {
		return err
	}
	for _, group := range groups {
		name := group.Metric.Group
		switch name {
		case "creature", "monster":
		case "water_ambient", "water_creature", "underground_water_creature", "axolotls":
			name = "aquatic"
		default:
			name = "other"
		}
		for _, v := range group.Values {
			if v.value != nil {
				s.Groups[name] += *v.value
			}
		}
	}
	return nil
}

func (s *snapshot) countMobs(now int64) error {
	allowed := strings.Split(creatures, "|")
	top := `topk(5, sum by (type) (minecraft_entities{` + target + `,type=~"` + creatures + `"}) > 0)`
	mobs, err := query(top, now, now, 1, "45s")
	if err != nil {
		return err
	}
	for _, mob := range mobs {
		for _, v := range mob.Values {
			if v.value != nil && slices.Contains(allowed, mob.Metric.Type) {
				s.Mobs[mob.Metric.Type] = *v.value
			}
		}
	}
	return nil
}

func (w *worlds[T]) set(name string, value T) {
	switch name {
	case "overworld":
		w.Overworld = value
	case "the_nether":
		w.Nether = value
	case "the_end":
		w.End = value
	}
}

func (p *point) record(name, world string, value *float64) {
	switch name {
	case "up":
		p.Up = value
	case "minecraft_tps":
		p.TPS = value
	case "minecraft_mspt":
		p.MSPT = value
	case "minecraft_entities":
		p.Entities = value
	case "minecraft_players_online":
		p.Dimensions.set(world, value)
	case "minecraft_loaded_chunks":
		p.set(world, value)
	}
}

func points(start, end, step int64) ([]point, error) {
	// Fabric scrapes every 30s. Do not extend the last sample across an outage.
	results, err := query(metrics, start, end, step, "45s")
	if err != nil {
		return nil, err
	}
	rows := make([]point, (end-start)/step+1)
	for _, r := range results {
		for _, v := range r.Values {
			p := &rows[(v.at-start)/step]
			p.record(r.Metric.Name, r.Metric.World, v.value)
		}
	}
	for i, p := range rows {
		if p.Up == nil || *p.Up != 1 {
			rows[i] = point{}
			rows[i].Up = p.Up
			continue
		}
		d := p.Dimensions
		if d.Overworld != nil && d.Nether != nil && d.End != nil {
			total := *d.Overworld + *d.Nether + *d.End
			rows[i].Players = &total
		}
	}
	return rows, nil
}

func (h history) refresh(now, duration, step int64) (history, error) {
	end := now - now%step
	start := end - duration
	next := history{Start: start, Step: step}
	// Reuse aligned samples apart from the tail, where remote writes can arrive late.
	if h.Step == step && h.Start <= start {
		offset := (start - h.Start) / step
		until := min(int64(len(h.Up)), (now-120-h.Start)/step+1)
		if offset < until {
			next.Up = h.Up[offset:until]
			next.Players = h.Players[offset:until]
			next.TPS = h.TPS[offset:until]
			next.MSPT = h.MSPT[offset:until]
			next.Entities = h.Entities[offset:until]
			next.Overworld = h.Overworld[offset:until]
			next.Nether = h.Nether[offset:until]
			next.End = h.End[offset:until]
		}
	}
	resume := start + int64(len(next.Up))*step
	if resume > end {
		return next, nil
	}
	rows, err := points(resume, end, step)
	if err != nil {
		return history{}, err
	}
	for _, p := range rows {
		next.Up = append(next.Up, p.Up)
		next.Players = append(next.Players, p.Players)
		next.TPS = append(next.TPS, p.TPS)
		next.MSPT = append(next.MSPT, p.MSPT)
		next.Entities = append(next.Entities, p.Entities)
		next.Overworld = append(next.Overworld, p.Overworld)
		next.Nether = append(next.Nether, p.Nether)
		next.End = append(next.End, p.End)
	}
	return next, nil
}

func playerHours(seconds int64) string {
	// Each 30-second sample represents 1/120 of a player-hour per player.
	return fmt.Sprintf(`sum(sum_over_time(minecraft_players_online{%s}[%ds])) / 120`, target, seconds)
}

func (c calendar) refresh(now int64) (calendar, error) {
	today := now - now%day
	next := calendar{Start: today - 364*day, Hours: make([]*float64, 365)}
	// Preserve daily totals beyond Prometheus retention, refreshing yesterday and today.
	kept := 0
	offset := (next.Start - c.Start) / day
	if len(c.Hours) == 365 && offset >= 0 && offset < 363 {
		kept = copy(next.Hours, c.Hours[offset:363])
	}
	resume := next.Start + int64(kept)*day
	results, err := query(playerHours(day), resume+day-1, today-1, day, "45s")
	if err != nil {
		return calendar{}, err
	}
	for _, r := range results {
		for _, v := range r.Values {
			if v.value != nil {
				rounded := math.Round(*v.value*100) / 100
				next.Hours[(v.at-next.Start)/day] = &rounded
			}
		}
	}
	next.Hours[364], err = scalar(playerHours(now-today+1), now)
	return next, err
}
