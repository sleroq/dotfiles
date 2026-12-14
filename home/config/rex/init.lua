rex.action {
  name = "new_tab_after_current",
  title = "New Tab After Current Tab",
  run = function()
    local view = assert(rex.session.view {})

    -- Let Rex inherit the source pane's directory and focus the new tab.
    rex.client.queue("client.tab.new")
    for i, tab in ipairs(view.windows) do
      if tab.window_id == view.active_window_id then
        for _ = i + 1, #view.windows do
          rex.client.queue("client.tab.move.backward")
        end
        break
      end
    end
  end,
}

rex.unbind("cmd+t")
rex.bind("cmd+t", "new_tab_after_current")
