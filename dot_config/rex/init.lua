-- Command to run in a new session. (Option)
local DEFAULT_COMMAND = "claude"

-- Repos outside ghq to list too.
local EXTRA_REPOS = { "~/.local/share/chezmoi" }

-- Print HOME, the ghq repos, then the extra repos given as arguments.
local LIST_REPOS = [[
echo "$HOME"
ghq list -p || exit
for p in "$@"; do
  case "$p" in "~/"*) p="$HOME/${p#??}" ;; esac
  if [ -d "$p" ]; then echo "$p"; fi
done
]]

local function list_repos(ctx)
  local cmd = { "sh", "-c", LIST_REPOS, "sh" }
  for _, path in ipairs(EXTRA_REPOS) do
    cmd[#cmd + 1] = path
  end
  local r, err = rex.exec.session(cmd, { block = ctx.block_id })
  if not r then
    error("failed to run ghq: " .. tostring(err), 0)
  end
  if not r.ok then
    error("failed to run ghq: " .. r.output, 0)
  end

  local lines = {}
  for line in r.output:gmatch("[^\r\n]+") do
    lines[#lines + 1] = line
  end
  local home = table.remove(lines, 1) or ""
  return lines, home
end

-- /home/user/ghq/... => ~/ghq/...
local function short(path, home)
  if home == "" then
    return path
  end
  return (path:gsub("^" .. home:gsub("%p", "%%%0"), "~"))
end

-- Go to a session on a remote host.
-- rex.client.queue("session.select") looks only on the local server, so instead ask the
-- remote server (rex.call goes to the server that owns ctx.session_id) to have the app
-- attached to the current session perform session.select there.
local function select_remote_session(ctx, session_id)
  -- rex.log does nothing inside config-file actions, so report problems with error()
  local list, err = rex.call("client.list", { session_id = ctx.session_id, kinds = { "app" } })
  if not list then
    error("go to session: client.list failed on " .. tostring(ctx.server) .. ": " .. tostring(err), 0)
  end

  -- Prefer the client that ran the action, if it has the same ID on the remote server
  local targets, ids = {}, {}
  for _, c in ipairs(list.clients or {}) do
    ids[#ids + 1] = tostring(c.client_id) .. "(" .. tostring(c.connection_state) .. ")"
    if c.connection_state ~= "lost" then
      if c.client_id == ctx.client_id then
        targets = { c }
        break
      end
      targets[#targets + 1] = c
    end
  end
  if #targets == 0 then
    error(
      "go to session: no app attached on "
        .. tostring(ctx.server)
        .. " (clients: "
        .. table.concat(ids, ", ")
        .. ", ctx.client_id: "
        .. tostring(ctx.client_id)
        .. ")",
      0
    )
  end

  for _, c in ipairs(targets) do
    local _, perr = rex.call("client.perform", {
      client_id = c.client_id,
      action = "session.select",
      args = { session_id = session_id },
    })
    if perr then
      error("go to session: session.select on " .. c.client_id .. " failed: " .. tostring(perr), 0)
    end
  end
end

-- Find a repo by full path, or by the end of it such as owner/repo or repo.
local function find_repo(repos, query)
  query = query:gsub("/+$", "")
  local found = {}
  for _, path in ipairs(repos) do
    if path == query then
      return path
    end
    if query ~= "" and path:sub(-#query - 1) == "/" .. query then
      found[#found + 1] = path
    end
  end
  if #found == 0 then
    error("repo not found: " .. query, 0)
  end
  if #found > 1 then
    error("repo is ambiguous: " .. query .. " (" .. table.concat(found, ", ") .. ")", 0)
  end
  return found[1]
end

-- From the CLI: rex do ghq_new_session repo=owner/repo [name=NAME] [command=COMMAND] --json
-- With repo set it asks nothing, and name defaults to the repo name.
-- command overrides DEFAULT_COMMAND; an empty command= only opens a shell.
rex.action({
  name = "ghq_new_session",
  title = "New Session",
  keywords = "ghq session new repository claude",
  args = { repo = "string?", name = "string?", command = "string?" },
  run = function(ctx, args)
    local repos, home = list_repos(ctx)
    local items = {}
    for _, path in ipairs(repos) do
      -- transeform: ~/ghq/github.com/owner/repo => owner/repo
      items[#items + 1] = {
        id = path,
        title = path:match("([^/]+/[^/]+)$") or path,
        subtitle = short(path, home),
        icon = "branch",
      }
    end
    if #items == 0 then
      error("repo not found", 0)
    end

    local dir
    if args.repo then
      dir = find_repo(repos, args.repo)
    else
      dir = rex.ui.pick({
        title = "repository",
        placeholder = "Filter by repo name",
        items = items,
      })
    end
    if not dir then
      return
    end

    -- Set repo name to initial session name
    local name = args.name
    if not name then
      name = dir:match("([^/]+)/?$")
      if not args.repo then
        name = rex.ui.input({ title = "Session Name", value = name })
      end
    end
    if not name or name == "" then
      return
    end

    local command = args.command or DEFAULT_COMMAND
    local options = { cwd = dir }
    if command and command ~= "" then
      options.initial_input = command .. "\r"
    end

    local res, err = rex.call("session.create", {
      label = name,
      initial_windows = {
        {
          layout = {
            block = {
              flavor = "com.superlogical.terminal.shell",
              options = options,
            },
          },
        },
      },
    })
    if not res then
      error("failed to create new session: " .. tostring(err), 0)
    end

    -- Go to the new session only when a person ran this in the app, not from the CLI
    if ctx.origin == "key" or ctx.origin == "palette" then
      if not ctx.server then
        rex.client.queue("session.select", { session_id = res.session_id })
      else
        select_remote_session(ctx, res.session_id)
      end
    end
    return { session_id = res.session_id, name = name, dir = dir }
  end,
})
rex.bind("cmd+shift+k", "ghq_new_session")
