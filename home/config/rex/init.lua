local cli = "/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"

-- Run independently: the Mac app only opens the tab after the key action returns.
local move_new_tab = [[
  local before = rex.args.before
  local view = assert(rex.session.view {})
  if #view.windows == #before then
    rex.wait("window_created", {}, 2)
    view = assert(rex.session.view {})
  end

  -- Only move a single newly appended, focused tab. Never move an existing one.
  if #view.windows ~= #before + 1 then return end
  for i, id in ipairs(before) do
    if view.windows[i].window_id ~= id then return end
  end
  local added = view.windows[#view.windows]
  if added.window_id == view.active_window_id then
    assert(rex.session.move_window {
      window_id = added.window_id,
      before_window_id = rex.args.successor,
    })
  end
]]

rex.action {
  name = "new_tab_after_current",
  title = "New Tab After Current Tab",
  run = function()
    local view = assert(rex.session.view {})
    local before, successor = {}, nil
    for i, tab in ipairs(view.windows) do
      before[i] = tab.window_id
      if tab.window_id == view.active_window_id then
        successor = view.windows[i + 1]
      end
    end
    if successor then
      assert(rex.exec.start({
        cli, "do", "-s", view.session_id, "-e", move_new_tab,
        "--args", rex.json.encode { before = before, successor = successor.window_id },
      }, { detach = true }))
    end
    rex.client.queue("client.tab.new")
  end,
}

rex.unbind("cmd+t")
rex.bind("cmd+t", "new_tab_after_current")
