/* Compile against the patched source: exercise real feature predicates and
 * headless renderer recovery without disturbing an existing session. */
#define main dwl_main
#include "dwl.c"
#undef main
#include <assert.h>
#include <sys/socket.h>
#include <wlr/backend/headless.h>
#include <wlr/render/pass.h>

static void
special_scrim(void)
{
	Monitor m = {.m = {0, 0, 1280, 720}, .overlay_open = 1};
	struct wlr_surface *surface = (void *)1;
	Client *hit = NULL;
	int i;
	scene = wlr_scene_create();
	for (i = 0; i < NUM_LAYERS; i++)
		layers[i] = wlr_scene_tree_create(&scene->tree);
	wl_list_init(&mons);
	wl_list_insert(&mons, &m.link);
	overlay_arrange(&m);
	assert(m.overlay_dim && m.overlay_dim->node.enabled);
	xytonode(100, 100, &surface, &hit, NULL, NULL, NULL);
	assert(!surface && !hit);
	assert(wlr_scene_node_at(&layers[LyrSpecial]->node, 100, 100, NULL, NULL)
		== &m.overlay_dim->node);
	m.overlay_open = 0;
	overlay_arrange(&m);
	assert(!m.overlay_dim->node.enabled);
	wlr_scene_node_destroy(&scene->tree.node);
	wl_list_remove(&m.link);
}

static void
special_fullscreen(void)
{
	struct wlr_xwayland_surface parent_surface = {0};
	Client parent = {.type = X11, .surface.xwayland = &parent_surface};
	struct wlr_scene_rect *floating, *fullscreen, *shell;
	static const float color[4] = {1, 1, 1, 1};
	int i;
	assert(special_layer(&parent) == LyrSpecial);
	parent.isfullscreen = 1;
	assert(special_layer(&parent) == LyrSpecialFS);
	scene = wlr_scene_create();
	for (i = 0; i < NUM_LAYERS; i++)
		layers[i] = wlr_scene_tree_create(&scene->tree);
	floating = wlr_scene_rect_create(layers[LyrSpecial], 100, 100, color);
	fullscreen = wlr_scene_rect_create(layers[LyrSpecialFS], 100, 100, color);
	wlr_scene_node_raise_to_top(&floating->node);
	assert(wlr_scene_node_at(&scene->tree.node, 50, 50, NULL, NULL) == &fullscreen->node);
	wlr_scene_node_set_enabled(&fullscreen->node, 0);
	assert(wlr_scene_node_at(&scene->tree.node, 50, 50, NULL, NULL) == &floating->node);
	wlr_scene_node_set_enabled(&fullscreen->node, 1);
	wlr_scene_node_raise_to_top(&floating->node);
	assert(wlr_scene_node_at(&scene->tree.node, 50, 50, NULL, NULL) == &fullscreen->node);
	shell = wlr_scene_rect_create(layers[LyrOverlay], 100, 100, color);
	assert(wlr_scene_node_at(&scene->tree.node, 50, 50, NULL, NULL) == &shell->node);
	wlr_scene_node_destroy(&scene->tree.node);
}

static void
shell_stacking(void)
{
	struct wlr_layer_surface_v1_state state = {.layer = ZWLR_LAYER_SHELL_V1_LAYER_TOP};
	struct wlr_scene_rect *nodes[NUM_LAYERS];
	static const float color[4] = {1, 1, 1, 1};
	/* Ascending scene order, including the ordinary panel/fullscreen boundary. */
	const int order[] = {LyrTop, LyrFS, LyrSpecial, LyrSpecialFS,
		LyrShell, LyrUnmanaged, LyrOverlay, LyrBlock};
	size_t i;
	assert(shell_layer(&state) == LyrTop);
	state.keyboard_interactive = ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_EXCLUSIVE;
	assert(shell_layer(&state) == LyrShell);
	state.keyboard_interactive = ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_ON_DEMAND;
	assert(shell_layer(&state) == LyrShell);
	state.layer = ZWLR_LAYER_SHELL_V1_LAYER_OVERLAY;
	assert(shell_layer(&state) == LyrOverlay);
	state.layer = ZWLR_LAYER_SHELL_V1_LAYER_BOTTOM;
	assert(shell_layer(&state) == LyrBottom);
	state.layer = ZWLR_LAYER_SHELL_V1_LAYER_BACKGROUND;
	assert(shell_layer(&state) == LyrBg);
	scene = wlr_scene_create();
	for (i = 0; i < NUM_LAYERS; i++)
		layers[i] = wlr_scene_tree_create(&scene->tree);
	for (i = 0; i < LENGTH(order); i++) {
		nodes[i] = wlr_scene_rect_create(layers[order[i]], 100, 100, color);
		wlr_scene_node_raise_to_top(&nodes[0]->node);
		assert(wlr_scene_node_at(&scene->tree.node, 50, 50, NULL, NULL) == &nodes[i]->node);
	}
	/* Removing each higher layer exposes exactly its predecessor. */
	for (i = LENGTH(order); i > 1; i--) {
		wlr_scene_node_set_enabled(&nodes[i - 1]->node, 0);
		assert(wlr_scene_node_at(&scene->tree.node, 50, 50, NULL, NULL) == &nodes[i - 2]->node);
	}
	wlr_scene_node_destroy(&scene->tree.node);
}

static void
initial_maximize_request(void)
{
	struct wlr_surface surface = {0};
	struct wlr_xdg_toplevel toplevel = {0};
	struct wlr_xdg_surface xdg = {.surface = &surface, .toplevel = &toplevel};
	Client c = {.type = XDGShell, .surface.xdg = &xdg};
	toplevel.base = &xdg;
	toplevel.requested.maximized = 1;
	/* Initial requests precede the first surface commit. The initial commit
	 * will consume requested state; no configure is legal before that. */
	maximizenotify(&c.maximize, NULL);
	assert(!c.maximized && !toplevel.scheduled.maximized);
	toplevel.requested.maximized = 0;
	maximizenotify(&c.maximize, NULL);
	assert(!c.maximized && !toplevel.scheduled.maximized);
}

static void
initial_floating_placement(void)
{
	Monitor m = {.w = {72, 24, 1208, 696}};
	struct wlr_surface surface = {0};
	struct wlr_xdg_toplevel toplevel = {0};
	struct wlr_xdg_surface xdg = {.surface = &surface, .toplevel = &toplevel};
	Client c = {.type = XDGShell, .mon = &m, .isfloating = 1,
		.maximized = 1, .geom = {0, 0, 640, 480}, .surface.xdg = &xdg};
	/* Pre-map maximize must not save an uninitialized rectangle. */
	window_initial_placement(&c);
	assert(!c.initially_placed && c.maximize_restore.width == 0);
	surface.mapped = 1;
	window_initial_placement(&c);
	assert(c.initially_placed && c.geom.x == 356 && c.geom.y == 132);
	assert(c.maximize_restore.x == 356 && c.maximize_restore.y == 132);
	assert(c.maximize_restore.width == 640 && c.maximize_restore.height == 480);
	/* Arrange/maximize, workspace changes, and remaps must not recenter. */
	c.geom = m.w;
	window_initial_placement(&c);
	assert(c.geom.x == 72 && c.maximize_restore.x == 356);
	c.geom = c.maximize_restore;
	m.w.x = 200;
	window_initial_placement(&c);
	assert(c.geom.x == 356 && c.geom.width == 640);
	/* A tiled first map consumes the policy; later floating is user-owned. */
	c.initially_placed = c.isfloating = c.maximized = 0;
	c.geom = (struct wlr_box){10, 20, 420, 240};
	window_initial_placement(&c);
	c.isfloating = 1;
	window_initial_placement(&c);
	assert(c.geom.x == 10);
}

static void
directional_boundaries(void)
{
	Monitor m = {0};
	Client a = {0}, b = {0};
	struct wlr_box left, right;
	wl_list_init(&clients);
	m.tagset[0] = 1;
	m.ratio[0] = 0.63f;
	a.mon = b.mon = &m;
	a.tags = b.tags = 1;
	wl_list_insert(&clients, &b.link);
	wl_list_insert(&clients, &a.link);
	panes_reconcile(&m);
	/* A left split places selected singleton left and the old group right. */
	assert(pane_cross(&a, -1));
	panes_reconcile(&m);
	assert(a.pane == 0 && b.pane == 1);
	assert(!pane_cross(&a, -1) && !pane_cross(&b, 1));
	assert(pane_neighbor(0, -1) == -1 && pane_neighbor(1, 1) == -1);
	assert(pane_neighbor(0, 1) == 1 && pane_neighbor(1, -1) == 0);
	/* Deliberately interleave global order opposite the destination edge. */
	wl_list_remove(&b.link);
	wl_list_insert(&clients, &b.link);
	/* Inward crossing merges, collapses the empty pane, and keeps ratio. */
	assert(pane_cross(&a, 1));
	assert(a.link.next == &b.link);
	panes_reconcile(&m);
	assert(a.pane == 0 && b.pane == 0 && !m.tabs[0][1]);
	assert(m.ratio[0] == 0.63f);
	/* A right split leaves the old group left. */
	assert(pane_cross(&b, 1));
	panes_reconcile(&m);
	assert(a.pane == 0 && b.pane == 1);
	assert(pane_cross(&b, -1));
	assert(b.link.prev == &a.link);
	panes_reconcile(&m);
	assert(a.pane == 0 && b.pane == 0 && !m.tabs[0][1]);
	m.w = (struct wlr_box){0, 0, 1000, 800};
	left = tiled_geometry(&m, (struct wlr_box){0, 0, 630, 800});
	right = tiled_geometry(&m, (struct wlr_box){630, 0, 370, 800});
	assert(left.x == 8 && left.y == 4 && left.height == 792);
	assert(right.x - (left.x + left.width) == 4);
	assert(right.x + right.width == 992);
	left = tiled_geometry(&m, (struct wlr_box){0, 0, 1000, 400});
	right = tiled_geometry(&m, (struct wlr_box){0, 400, 1000, 400});
	assert(right.y - (left.y + left.height) == 4);
	assert(right.y + right.height == 796);
}

static void
floating_bounds(void)
{
	struct wlr_surface surface = {0};
	struct wlr_xdg_toplevel toplevel = {0};
	struct wlr_xdg_surface xdg = {.surface = &surface, .toplevel = &toplevel};
	Client c = {.type = XDGShell, .surface.xdg = &xdg, .isfloating = 1};
	struct wlr_box bounds = {100, 50, 800, 600};
	toplevel.base = &xdg;
	c.geom = (struct wlr_box){900, 650, 1200, 900};
	applybounds(&c, &bounds);
	assert(c.geom.x == 899 && c.geom.y == 649);
	c.geom.x = -1100;
	c.geom.y = -850;
	applybounds(&c, &bounds);
	assert(c.geom.x == -1099 && c.geom.y == -849);
	applybounds(&c, &bounds);
	assert(c.geom.x == -1099 && c.geom.y == -849);
}

static int destroyed_renderers;

static void
count_renderer_destroy(struct wl_listener *listener, void *data)
{
	wl_list_remove(&listener->link);
	destroyed_renderers++;
}

static void
deferred_gpu_reset(void)
{
	Monitor m = {0};
	struct wl_event_loop *loop;
	struct wl_listener destroy = {.notify = count_renderer_destroy};
	struct wlr_output_state state;
	struct wlr_render_pass *pass;
	const char *renderer_env = getenv("WLR_RENDERER");
	char *saved_renderer = renderer_env ? strdup(renderer_env) : NULL;
	int i;

	assert(setenv("WLR_RENDERER", "pixman", 1) == 0);
	dpy = wl_display_create();
	assert(dpy);
	loop = wl_display_get_event_loop(dpy);
	backend = wlr_headless_backend_create(loop);
	assert(backend);
	drw = wlr_renderer_autocreate(backend);
	assert(drw);
	alloc = wlr_allocator_autocreate(backend, drw);
	assert(alloc);
	compositor = wlr_compositor_create(dpy, 6, drw);
	assert(compositor);
	wl_signal_add(&drw->events.lost, &gpu_reset);
	wl_list_init(&mons);
	m.wlr_output = wlr_headless_add_output(backend, 64, 64);
	assert(m.wlr_output);
	wl_list_insert(&mons, &m.link);
	assert(wlr_output_init_render(m.wlr_output, alloc, drw));
	wlr_output_state_init(&state);
	wlr_output_state_set_enabled(&state, true);
	assert(wlr_output_commit_state(m.wlr_output, &state));
	wlr_output_state_finish(&state);
	assert(!m.wlr_output->needs_frame);

	for (i = 0; i < 2; i++) {
		struct wlr_renderer *old_drw = drw;
		struct wlr_allocator *old_alloc = alloc;
		wl_signal_add(&old_drw->events.destroy, &destroy);
		/* A second loss before idle must not queue another recovery. */
		wl_signal_emit_mutable(&old_drw->events.lost, NULL);
		wl_signal_emit_mutable(&old_drw->events.lost, NULL);
		assert(drw == old_drw && alloc == old_alloc);
		assert(compositor->renderer == old_drw);
		assert(m.wlr_output->renderer == old_drw);
		assert(m.wlr_output->allocator == old_alloc);
		assert(destroyed_renderers == i);
		assert(!wl_signal_get(&old_drw->events.lost, gpureset));
		wl_event_loop_dispatch_idle(loop);
		assert(drw != old_drw && alloc != old_alloc);
		assert(compositor->renderer == drw);
		assert(m.wlr_output->renderer == drw);
		assert(m.wlr_output->allocator == alloc);
		assert(destroyed_renderers == i + 1);
		assert(wl_signal_get(&drw->events.lost, gpureset) == &gpu_reset);
		assert(m.wlr_output->needs_frame);
		wlr_output_state_init(&state);
		pass = wlr_output_begin_render_pass(m.wlr_output, &state, NULL);
		assert(pass);
		wlr_render_pass_add_rect(pass, &(struct wlr_render_rect_options){
			.box = {0, 0, 64, 64}, .color = {1, 0, 0, 1},
		});
		assert(wlr_render_pass_submit(pass));
		assert(wlr_output_commit_state(m.wlr_output, &state));
		wlr_output_state_finish(&state);
		assert(!m.wlr_output->needs_frame);
	}

	wl_list_remove(&m.link);
	wl_list_remove(&gpu_reset.link);
	wlr_backend_destroy(backend);
	wlr_allocator_destroy(alloc);
	wlr_renderer_destroy(drw);
	wl_display_destroy(dpy);
	if (saved_renderer) {
		assert(setenv("WLR_RENDERER", saved_renderer, 1) == 0);
		free(saved_renderer);
	} else {
		assert(unsetenv("WLR_RENDERER") == 0);
	}
}

static void
check_decoration_destroy(struct wl_listener *listener, void *data)
{
	Client *c;
	/* Moving clients off the last output still calls arrange(oldmon). */
	wl_list_for_each(c, &clients, link)
		assert(!c->mon);
	wl_list_remove(&listener->link);
}

static void
remove_grouped_output(void)
{
	struct wlr_xwayland_surface surface = {.title = "test"};
	Client c = {.type = X11, .surface.xwayland = &surface, .tags = 1};
	struct wl_listener strip = {.notify = check_decoration_destroy};
	struct wl_listener dim = {.notify = check_decoration_destroy};
	struct wlr_backend *headless;
	struct wlr_surface hidden = {0};
	struct wlr_scene_surface *view;
	struct wl_client *client;
	int sockets[2];

	if (setenv("WLR_BACKENDS", "headless", 1) ||
			setenv("WLR_HEADLESS_OUTPUTS", "1", 1) ||
			setenv("WLR_RENDERER", "pixman", 1))
		die("headless test environment:");
	selmon = NULL;
	setup();
	assert(wlr_backend_start(backend));
	assert(selmon && wl_list_length(&mons) == 1);
	c.mon = selmon;
	wl_list_insert(&clients, &c.link);
	selmon->grouped[0] = selmon->overlay_open = 1;
	group_tabs_render(selmon, 0, selmon->w);
	overlay_arrange(selmon);
	wl_signal_add(&selmon->strips[0].scene->node.events.destroy, &strip);
	wl_signal_add(&selmon->overlay_dim->node.events.destroy, &dim);

	/* A surface first mapped behind the lock has never entered this output.
	 * Removing the last monitor shrinks locked_bg, exposing that surface. */
	wlr_scene_node_set_enabled(&locked_bg->node, true);
	assert(socketpair(AF_UNIX, SOCK_STREAM, 0, sockets) == 0);
	client = wl_client_create(dpy, sockets[0]);
	assert(client);
	hidden.resource = wl_resource_create(client, &wl_surface_interface, 1, 0);
	assert(hidden.resource);
	wl_list_init(&hidden.current_outputs);
	wl_signal_init(&hidden.events.destroy);
	wl_signal_init(&hidden.events.commit);
	wlr_addon_set_init(&hidden.addons);
	pixman_region32_init(&hidden.opaque_region);
	view = wlr_scene_surface_create(layers[LyrTile], &hidden);
	assert(view);
	wlr_scene_buffer_set_buffer(view->buffer, selmon->strips[0].scene->buffer);
	assert(wl_list_empty(&hidden.current_outputs));

	headless = selmon->wlr_output->backend;
	wlr_output_destroy(selmon->wlr_output);
	assert(!c.mon && !selmon && wl_list_empty(&mons));
	assert(wl_list_empty(&hidden.current_outputs));
	wl_list_remove(&c.link);

	/* The surface should stay hidden until unlock on the new monitor. */
	assert(wlr_headless_add_output(headless, 1280, 720));
	assert(selmon && !view->buffer->primary_output);
	wlr_scene_node_set_enabled(&locked_bg->node, false);
	assert(view->buffer->primary_output == selmon->scene_output);
	assert(wl_list_length(&hidden.current_outputs) == 1);
	wlr_surface_send_leave(&hidden, selmon->wlr_output);
	assert(wl_list_empty(&hidden.current_outputs));
	wl_signal_emit_mutable(&hidden.events.destroy, &hidden);
	pixman_region32_fini(&hidden.opaque_region);
	wlr_addon_set_finish(&hidden.addons);
	wl_client_destroy(client);
	close(sockets[1]);
	assert(wl_list_empty(&layers[LyrTile]->children));
	assert(wl_list_empty(&layers[LyrSpecial]->children));
	cleanup();
}

int
main(void)
{
	Monitor m = {0};
	Client a = {0}, b = {0}, c = {0};
	struct xkb_context *context;
	struct xkb_keymap *keymap;
	struct wlr_keyboard_group *group;
	size_t i, j;
	special_scrim();
	special_fullscreen();
	shell_stacking();
	/* Workspace and utility shortcuts must never shadow one another. */
	for (i = 0; i < LENGTH(keys); i++)
		for (j = i + 1; j < LENGTH(keys); j++)
			assert(keys[i].mod != keys[j].mod || keys[i].keysym != keys[j].keysym);
	wl_list_init(&clients);
	wl_list_init(&mons);
	wl_list_insert(&mons, &m.link);
	m.tagset[0] = 1;
	m.lt[0] = &layouts[0];
	m.grouped[0] = 1;
	m.ratio[0] = 0.63f;
	a.mon = b.mon = c.mon = &m;
	a.tags = b.tags = c.tags = 1;
	c.pane = 1;
	wl_list_insert(&clients, &c.link);
	wl_list_insert(&clients, &b.link);
	wl_list_insert(&clients, &a.link);
	panes_reconcile(&m);
	assert(group_navigation(&a));
	a.isfloating = 1;
	assert(!group_navigation(&a));
	a.isfloating = 0;
	a.overlay = 1;
	assert(!group_navigation(&a));
	a.overlay = 0;
	assert(client_visible(&a, &m));
	assert(!client_visible(&b, &m));
	assert(client_visible(&c, &m));
	/* Inactive tabs remain enumerated and retain ordinary workspace tags. */
	assert(wl_list_length(&clients) == 3 && b.tags == 1);
	m.tabs[0][0] = &b;
	panes_reconcile(&m);
	assert(!client_visible(&a, &m) && client_visible(&b, &m));
	/* Hidden overlay wins over sticky; show/hide never mutates tag membership. */
	b.overlay = b.isfloating = b.sticky = 1;
	m.overlay_focus = &b;
	panes_reconcile(&m);
	assert(!client_visible(&b, &m));
	m.overlay_open = 1;
	assert(client_visible(&b, &m));
	assert(client_focusable(&b, &m));
	assert(client_visible(&a, &m) && !client_focusable(&a, &m));
	assert(client_visible(&c, &m) && !client_focusable(&c, &m));
	{
		Monitor other = {.tagset = {1}, .lt = {&layouts[0]}};
		Client ordinary = {.mon = &other, .tags = 1};
		assert(client_focusable(&ordinary, &other));
	}
	wl_list_init(&fstack);
	wl_list_insert(&fstack, &a.flink);
	assert(focustop(&m) == NULL); /* Empty special workspace has no fallback. */
	wl_list_insert(&fstack, &b.flink);
	assert(focustop(&m) == &b);
	wl_list_remove(&a.flink);
	wl_list_remove(&b.flink);
	/* Explicit floating toggles must preserve overlay's always-floating mode. */
	selmon = &m;
	wl_list_init(&fstack);
	wl_list_insert(&fstack, &b.flink);
	togglefloating(NULL);
	assert(b.overlay && b.isfloating);
	wl_list_remove(&b.flink);
	m.tagset[0] = 2;
	assert(client_visible(&b, &m) && b.tags == 1);
	assert(!client_visible(&a, &m));
	m.overlay_open = 0;
	assert(!client_visible(&b, &m));
	assert(!client_focusable(&a, &m));
	/* Closing the first pane collapses the second without resetting ratio. */
	m.tagset[0] = 1;
	assert(client_focusable(&a, &m));
	wl_list_remove(&a.link);
	window_forget(&a);
	panes_reconcile(&m);
	assert(c.pane == 0 && m.tabs[0][0] == &c && !m.tabs[0][1]);
	assert(m.ratio[0] == 0.63f);
	/* Unmap clears every saved focus/tab pointer, across workspaces. */
	m.underlay_focus = &b;
	m.tabs[5][1] = &b;
	window_forget(&b);
	assert(!m.overlay_focus && !m.underlay_focus && !m.tabs[5][1]);
	/* Public XKB APIs restore the effective layout on the actual keyboard. */
	context = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
	keymap = xkb_keymap_new_from_names(context, &xkb_rules, XKB_KEYMAP_COMPILE_NO_FLAGS);
	assert(keymap);
	group = wlr_keyboard_group_create();
	assert(wlr_keyboard_set_keymap(&group->keyboard, keymap));
	window_keyboard_layout(&group->keyboard, 1);
	assert(group->keyboard.modifiers.group == 1);
	assert(xkb_state_serialize_layout(group->keyboard.xkb_state, XKB_STATE_LAYOUT_EFFECTIVE) == 1);
	window_keyboard_layout(&group->keyboard, 0);
	assert(group->keyboard.modifiers.group == 0);
	wlr_keyboard_group_destroy(group);
	xkb_keymap_unref(keymap);
	xkb_context_unref(context);
	assert(group_tab_index(32, 100, 3) == 0);
	assert(group_tab_index(33, 100, 3) == 1);
	assert(group_tab_index(65, 100, 3) == 1);
	assert(group_tab_index(66, 100, 3) == 2);
	floating_bounds();
	directional_boundaries();
	initial_maximize_request();
	initial_floating_placement();
	deferred_gpu_reset();
	remove_grouped_output();
	return 0;
}
