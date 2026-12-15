package main

import (
	"encoding/json"
	"fmt"
	"math"
	"net/http"
	"net/url"
	"strconv"
	"time"
)

const target = `job="fabric",instance="Slekek"`

var client = http.Client{Timeout: 30 * time.Second}

type series struct {
	Metric struct {
		Name  string `json:"__name__"`
		World string `json:"world"`
		Group string `json:"group"`
		Type  string `json:"type"`
	} `json:"metric"`
	Values []sample `json:"values"`
}

type sample struct {
	at    int64
	value *float64
}

// Prometheus returns [unix seconds, "value"]. Its non-finite readings are gaps in JSON.
func (s *sample) UnmarshalJSON(data []byte) error {
	var pair [2]json.RawMessage
	if err := json.Unmarshal(data, &pair); err != nil {
		return err
	}
	if err := json.Unmarshal(pair[0], &s.at); err != nil {
		return err
	}
	var raw string
	if err := json.Unmarshal(pair[1], &raw); err != nil {
		return err
	}
	v, err := strconv.ParseFloat(raw, 64)
	if err != nil {
		return err
	}
	if !math.IsNaN(v) && !math.IsInf(v, 0) {
		s.value = &v
	}
	return nil
}

func query(expr string, start, end, step int64, lookback string) ([]series, error) {
	params := url.Values{
		"query": {expr}, "lookback_delta": {lookback},
		"start": {strconv.FormatInt(start, 10)}, "end": {strconv.FormatInt(end, 10)},
		"step": {strconv.FormatInt(step, 10)},
	}
	resp, err := client.Get("http://127.0.0.1:9090/api/v1/query_range?" + params.Encode())
	if err != nil {
		return nil, err
	}
	defer func() { _ = resp.Body.Close() }()
	var result struct {
		Status string `json:"status"`
		Error  string `json:"error"`
		Data   struct {
			Result []series `json:"result"`
		} `json:"data"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&result); err != nil {
		return nil, err
	}
	if resp.StatusCode != http.StatusOK || result.Status != "success" {
		return nil, fmt.Errorf("prometheus %s: %s", resp.Status, result.Error)
	}
	return result.Data.Result, nil
}

func scalar(expr string, now int64) (*float64, error) {
	results, err := query(expr, now, now, 1, "30d")
	if err != nil || len(results) == 0 || len(results[0].Values) == 0 {
		return nil, err
	}
	return results[0].Values[0].value, nil
}
