local M = {}

local defaults = {
  endpoint = "http://localhost:8080",
  model = "plamo-3-translate-2b",
  source_lang = "en",
  target_lang = "ja",
  timeout = 30,
}

local config = vim.deepcopy(defaults)
local state = {
  win = nil,
  request_id = 0,
}

--- Build a PFML3 prompt for PLaMo 3 Translate models.
---@param text string
---@param source_lang? string
---@param target_lang string
---@return string
local function build_plamo_prompt(text, source_lang, target_lang)
  local input_lang = ""
  if source_lang and source_lang ~= "" then
    input_lang = "<|plamo:key|>lang<|plamo:val|>" .. source_lang
  end
  return "<|plamo:tag|>dataset<|plamo:msg|>translation"
    .. "<|plamo:tag|>input"
    .. input_lang
    .. "<|plamo:msg|>"
    .. text
    .. "<|plamo:tag|>output<|plamo:key|>lang<|plamo:val|>"
    .. target_lang
    .. "<|plamo:msg|>"
end

--- Resolve the llama-server /v1/completions URL from the configured endpoint.
---@param endpoint string
---@return string
local function resolve_completions_url(endpoint)
  local base = endpoint:gsub("/+$", "")
  if base:match("/v1/completions$") then
    return base
  end
  return base .. "/v1/completions"
end

--- Extract a concise error message from an HTTP error response body.
---@param body string
---@return string
local function extract_http_error(body)
  local ok, decoded = pcall(vim.json.decode, body)
  if ok and type(decoded) == "table" then
    if type(decoded.error) == "table" and type(decoded.error.message) == "string" then
      return vim.trim(decoded.error.message)
    elseif type(decoded.error) == "string" then
      return vim.trim(decoded.error)
    end
  end
  local trimmed = vim.trim(body)
  if #trimmed > 200 then
    return trimmed:sub(1, 200) .. "..."
  end
  return trimmed
end

--- Translate text asynchronously using llama-server's /v1/completions endpoint.
---@param text string
---@param cfg table
---@param on_done fun(translated?: string, err?: string)
local function translate_llama(text, cfg, on_done)
  local url = resolve_completions_url(cfg.endpoint)
  local ok_encode, payload = pcall(vim.json.encode, {
    model = cfg.model,
    prompt = build_plamo_prompt(text, cfg.source_lang, cfg.target_lang),
    temperature = 0,
    stop = { "<|plamo:tag|>", "<|plamo:bos|>" },
  })
  if not ok_encode then
    on_done(nil, "Failed to encode JSON request: " .. tostring(payload))
    return
  end

  local cmd = {
    "curl",
    "-sS",
    "--max-time",
    tostring(cfg.timeout),
    "-w",
    "\n%{http_code}",
    "-X",
    "POST",
    url,
    "-H",
    "Content-Type: application/json",
    "--data-binary",
    "@-",
  }

  local ok_sys, sys_err = pcall(vim.system, cmd, {
    text = true,
    stdin = payload,
    timeout = (cfg.timeout + 5) * 1000,
  }, function(res)
    if res.code ~= 0 then
      if res.code == 28 or res.code == 124 then
        on_done(nil, "Request timed out")
        return
      end
      local stderr = vim.trim(res.stderr or "")
      on_done(nil, stderr ~= "" and stderr or ("curl exited with code " .. tostring(res.code)))
      return
    end

    local stdout = res.stdout or ""
    local body, status_str = stdout:match("^(.*)\n(%d%d%d)%s*$")
    if not status_str then
      status_str = stdout:match("^(%d%d%d)%s*$")
      body = ""
    end

    local status = tonumber(status_str)
    if not status then
      on_done(nil, "Invalid HTTP response")
      return
    end

    if status < 200 or status >= 300 then
      local msg = extract_http_error(body or "")
      on_done(nil, "HTTP " .. status .. (msg ~= "" and (": " .. msg) or ""))
      return
    end

    local ok_decode, data = pcall(vim.json.decode, body or "")
    if not ok_decode or type(data) ~= "table" then
      on_done(nil, "Invalid JSON response")
      return
    end

    local choice = type(data.choices) == "table" and data.choices[1] or nil
    local raw_text = type(choice) == "table" and choice.text or nil
    if type(raw_text) ~= "string" then
      on_done(nil, "Unexpected response format")
      return
    end

    local translated = vim.trim(raw_text)
    if translated == "" then
      on_done(nil, "Empty translation returned")
      return
    end

    on_done(translated, nil)
  end)

  if not ok_sys then
    on_done(nil, "Failed to invoke curl: " .. tostring(sys_err))
  end
end

--- Display translated text in a read-only floating window near the cursor.
---@param text string
local function show_float(text)
  if state.win and vim.api.nvim_win_is_valid(state.win) then
    vim.api.nvim_win_close(state.win, true)
  end

  local buf = vim.api.nvim_create_buf(false, true)
  local lines = vim.split(text, "\n", { plain = true })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)

  vim.bo[buf].modifiable = false
  vim.bo[buf].readonly = true
  vim.bo[buf].bufhidden = "wipe"

  local content_max_width = 0
  for _, line in ipairs(lines) do
    local w = vim.fn.strdisplaywidth(line)
    if w > content_max_width then
      content_max_width = w
    end
  end

  local max_width = math.max(10, math.min(math.floor(vim.o.columns * 0.8), vim.o.columns - 4))
  local width = math.min(math.max(content_max_width, 20), max_width)

  local total_height = 0
  for _, line in ipairs(lines) do
    local w = vim.fn.strdisplaywidth(line)
    total_height = total_height + math.max(1, math.ceil(w / width))
  end
  local max_height = math.max(1, math.min(math.floor(vim.o.lines * 0.6), vim.o.lines - 4))
  local height = math.min(total_height, max_height)

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "cursor",
    row = 1,
    col = 0,
    width = width,
    height = height,
    style = "minimal",
    border = "rounded",
    title = " Translate ",
    title_pos = "center",
  })

  state.win = win
  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true

  local function close_win()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end

  vim.keymap.set("n", "q", close_win, { buffer = buf, nowait = true, silent = true })
  vim.keymap.set("n", "<Esc>", close_win, { buffer = buf, nowait = true, silent = true })
end

--- Configure translate.nvim options.
---@param opts? table
function M.setup(opts)
  config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
end

--- Translate the given text asynchronously and show the result in a floating window.
---@param text string
function M.translate(text)
  if type(text) ~= "string" or vim.trim(text) == "" then
    vim.notify("translate.nvim: No text to translate", vim.log.levels.WARN)
    return
  end

  state.request_id = state.request_id + 1
  local req_id = state.request_id

  translate_llama(text, config, function(result, err)
    vim.schedule(function()
      if req_id ~= state.request_id then
        return
      end
      if err then
        vim.notify("translate.nvim: " .. err, vim.log.levels.ERROR)
        return
      end
      show_float(result)
    end)
  end)
end

--- Translate the word under the cursor.
function M.translate_word()
  local word = vim.fn.expand("<cword>")
  if word == "" then
    vim.notify("translate.nvim: No word under cursor", vim.log.levels.WARN)
    return
  end
  M.translate(word)
end

-- Keep ordinary comments and Rust/Zig documentation comments separate.
local function comment(line)
  return line:match("^%s*(//[/!]?)%s*(.-)%s*$")
end

local function continues(body)
  return body ~= "" and not body:match("^[-*+]%s")
    and not body:match("^%d+[.)]%s") and not body:match("^```")
end

local function selection_text(lines)
  local out, previous, fenced = {}, nil, nil
  for _, line in ipairs(lines) do
    local marker, body = comment(line)
    if marker ~= fenced then fenced = nil end
    if marker and body:match("^```") then
      fenced = not fenced and marker or nil
    end
    if not fenced and marker and marker == previous and continues(body) then
      out[#out] = out[#out] .. " " .. body
    else
      out[#out + 1] = body or line
    end
    previous = body and body ~= "" and not body:match("^```") and marker or nil
  end
  return table.concat(out, "\n")
end

--- Translate the current line or its surrounding comment paragraph.
function M.translate_line()
  local line = vim.api.nvim_get_current_line()
  if vim.trim(line) == "" then
    vim.notify("translate.nvim: Current line is empty", vim.log.levels.WARN)
    return
  end
  local marker, body = comment(line)
  if not marker or body == "" or body:match("^```") then
    return M.translate(line)
  end

  local first = vim.fn.line(".")
  local last = first
  while first > 1 and continues(body) do
    local prefix, above = comment(vim.fn.getline(first - 1))
    if prefix ~= marker or above == "" or above:match("^```") then break end
    first, body = first - 1, above
  end
  while true do
    local prefix, below = comment(vim.fn.getline(last + 1))
    if prefix ~= marker or not continues(below) then break end
    last = last + 1
  end
  M.translate(selection_text(vim.fn.getline(first, last)))
end

--- Translate the current or last Visual mode selection.
function M.translate_visual()
  local mode = vim.fn.mode()
  local lines
  if mode == "v" or mode == "V" or mode == "\22" then
    lines = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = mode })
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
  else
    local visual_mode = vim.fn.visualmode()
    if visual_mode == "" then
      vim.notify("translate.nvim: No visual selection", vim.log.levels.WARN)
      return
    end
    lines = vim.fn.getregion(vim.fn.getpos("'<"), vim.fn.getpos("'>"), { type = visual_mode })
  end

  local text = selection_text(lines)
  if vim.trim(text) == "" then
    vim.notify("translate.nvim: Visual selection is empty", vim.log.levels.WARN)
    return
  end
  M.translate(text)
end

return M
