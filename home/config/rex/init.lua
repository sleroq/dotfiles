rex.unbind("cmd+t")
rex.bind("cmd+t", function()
  local view = assert(rex.session.view {})
  local tab = assert(rex.session.new_window {
    layout = rex.layout.block { flavor = "com.superlogical.terminal.shell" },
  })

  -- Rex appends new tabs, so only move the tab if the old one had a successor.
  for i = 1, #view.windows - 1 do
    if view.windows[i].window_id == view.active_window_id then
      assert(rex.session.move_window {
        window_id = tab.window_id,
        before_window_id = view.windows[i + 1].window_id,
      })
      break
    end
  end
  return true
end)
