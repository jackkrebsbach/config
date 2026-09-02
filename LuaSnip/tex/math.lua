local ls = require("luasnip")
local fmta = require("luasnip.extras.fmt").fmta
local helpers = require("luasnip-helpers")

local tex = helpers.tex_utils
local get_visual = helpers.get_visual

local s = ls.snippet
local i = ls.insert_node
local f = ls.function_node
local d = ls.dynamic_node

return {
  -- SUPERSCRIPT
  s({ trig = "([%w%)%]%}])'", wordTrig = false, regTrig = true, snippetType = "autosnippet" },
    fmta(
      "<>^{<>}",
      {
        f(function(_, snip) return snip.captures[1] end),
        d(1, get_visual),
      }
    ),
    { condition = tex.in_mathzone }
  ),
  -- SUBSCRIPT
  s({ trig = "([%w%)%]%}]);", wordTrig = false, regTrig = true, snippetType = "autosnippet" },
    fmta(
      "<>_{<>}",
      {
        f(function(_, snip) return snip.captures[1] end),
        d(1, get_visual),
      }
    ),
    { condition = tex.in_mathzone }
  ),
  -- INTEGRAL with upper and lower limit
  s({ trig = "intt", snippetType = "autosnippet" },
    fmta(
      "\\int_{<>}^{<>}",
      {
        i(1),
        i(2),
      }
    ),
    { condition = tex.in_mathzone }
  ),
  -- INTEGRAL from positive to negative infinity
  s({ trig = "intf", snippetType = "autosnippet" },
    fmta(
      "\\int_{\\infty}^{\\infty}",
      {}
    ),
    { condition = tex.in_mathzone }
  ),
  -- MATRIX, i.e. \vec
  s({ trig = "mt", snippetType = "autosnippet" },
    fmta(
      "\\mat{<>}",
      {
        d(1, get_visual),
      }
    ),
    { condition = tex.in_mathzone }
  ),

}
