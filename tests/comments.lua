local lines, row, result
vim = {
  deepcopy = function(t) return t end,
  trim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end,
  api = { nvim_get_current_line = function() return lines[row] end },
  fn = {
    mode = function() return "n" end,
    visualmode = function() return "V" end,
    getregion = function() return lines end,
    getpos = function() return {} end,
    line = function() return row end,
    getline = function(i, j)
      if not j then return lines[i] or "" end
      local t = {}
      for k = i, j do t[#t + 1] = lines[k] end
      return t
    end,
  },
}
local m = dofile(arg[1] or "lua/translate/init.lua")
m.translate = function(s) result = s end
local function check(input, cursor, expected)
  lines, row, result = input, cursor, nil
  if row then m.translate_line() else m.translate_visual() end
  assert(result == expected, tostring(result))
end
local example = { "// I am a", "// man" }
check(example, nil, "I am a man")
check(example, 1, "I am a man")
check(example, 2, "I am a man")
check({"  /// One ", " /// two", "///", "/// three"}, nil, "One two\n\nthree")
check({"//! a", "//! b", "// c"}, 2, "a b")
check({"// a", "", "// b"}, 3, "b")
check({"// - a", "// b", "// - c"}, 2, "- a b")
check({"// a", "let x = 1;", "// b"}, nil, "a\nlet x = 1;\nb")
check({"ordinary", "text"}, nil, "ordinary\ntext")
check({"// ```", "// a", "// b", "// ```"}, nil, "```\na\nb\n```")
print("10 checks passed")
