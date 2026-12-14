local HOME = os.getenv("HOME")

local function ghq_repos()
  local list = {}
  local r = rex.exec({ "ghq", "list", "-p" })
  if r and r.ok then
    for line in r.stdout:gmatch("[^\n]+") do
      list[#list + 1] = line
    end
  end
  return list
end

local function short(path)
  return (path:gsub("^" .. HOME:gsub("%p", "%%%0"), "~"))
end

rex.action({
  name = "ghq_claude_session",
  title = "New Claude Session",
  keywords = "ghq claude session new repository",
  run = function(ctx)
    local items = {}
    for _, path in ipairs(ghq_repos()) do
      -- transeform: ~/ghq/github.com/owner/repo => owner/repo
      items[#items + 1] = {
        id = path,
        title = path:match("([^/]+/[^/]+)$") or path,
        subtitle = short(path),
        icon = "branch",
      }
    end
    if #items == 0 then
      error("ghq repo not found", 0)
    end

    local dir = rex.ui.pick({
      title = "repository",
      placeholder = "Filter by repo name",
      items = items,
    })
    if not dir then
      return
    end

    -- Set repo name to initial session name
    local name = rex.ui.input({
      title = "Session Name",
      value = dir:match("([^/]+)/?$"),
    })
    if not name or name == "" then
      return
    end

    local res, err = rex.call("session.create", {
      label = name,
      initial_windows = {
        {
          layout = {
            block = {
              flavor = "com.superlogical.terminal.shell",
              options = { cwd = dir, initial_input = "claude\r" },
            },
          },
        },
      },
    })
    if not res then
      error("failed to create new session: " .. tostring(err), 0)
    end
    rex.client.queue("session.select", { session_id = res.session_id })
  end,
})
rex.bind("cmd+shift+g", "ghq_claude_session")
