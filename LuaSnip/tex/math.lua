local ls = require("luasnip")
local fmta = require("luasnip.extras.fmt").fmta
local helpers = require("luasnip-helpers")

local tex = helpers.tex_utils
local get_visual = helpers.get_visual

local s = ls.snippet
local i = ls.insert_node
local f = ls.function_node
local d = ls.dynamic_node

local greek = {}
for name in ("alpha beta gamma delta epsilon varepsilon zeta eta theta vartheta iota kappa lambda mu nu xi pi rho sigma tau upsilon phi varphi chi psi omega Gamma Delta Theta Lambda Xi Pi Sigma Upsilon Phi Psi Omega"):gmatch("%a+") do
  greek["\\" .. name] = true
end

return {
  -- BOLD: bf and bs, or straight after a letter or Greek command (Ibf, \Phibs)
  s({ trig = "bf", snippetType = "autosnippet" },
    fmta("\\mathbf{<>}", { d(1, get_visual) }),
    { condition = tex.in_mathzone }
  ),
  s({ trig = "bs", snippetType = "autosnippet" },
    fmta("\\boldsymbol{<>}", { d(1, get_visual) }),
    { condition = tex.in_mathzone }
  ),
  s({ trig = "%f[%a\\](\\?%a+)b([fs])", wordTrig = false, regTrig = true, snippetType = "autosnippet" },
    f(function(_, snip)
      return (snip.captures[2] == "f" and "\\mathbf{" or "\\boldsymbol{") .. snip.captures[1] .. "}"
    end),
    { condition = function(_, _, captures)
      return (#captures[1] == 1 or greek[captures[1]]) and tex.in_mathzone()
    end }
  ),
  -- CALLIGRAPHIC: mc, or straight after a letter (Lmc)
  s({ trig = "mc", snippetType = "autosnippet" },
    fmta("\\mathcal{<>}", { d(1, get_visual) }),
    { condition = tex.in_mathzone }
  ),
  s({ trig = "%f[%a\\](%a)mc", wordTrig = false, regTrig = true, snippetType = "autosnippet" },
    f(function(_, snip) return "\\mathcal{" .. snip.captures[1] .. "}" end),
    { condition = tex.in_mathzone }
  ),
  -- BLACKBOARD: bb, or straight after a letter (Rbb)
  s({ trig = "bb", snippetType = "autosnippet" },
    fmta("\\mathbb{<>}", { d(1, get_visual) }),
    { condition = tex.in_mathzone }
  ),
  s({ trig = "%f[%a\\](%a)bb", wordTrig = false, regTrig = true, snippetType = "autosnippet" },
    f(function(_, snip) return "\\mathbb{" .. snip.captures[1] .. "}" end),
    { condition = tex.in_mathzone }
  ),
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
