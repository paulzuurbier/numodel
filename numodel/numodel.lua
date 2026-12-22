-- ====================================================================
-- numodel.lua --- Lua data store for the numodel package (per-prefix)
-- numodel.lua  v0.16.0  2026/12/22
-- ====================================================================
--
-- Copyright (C) 2026 Paul Zuurbier <mail@paulzuurbier.nl>
--
-- This work may be distributed and/or modified under the conditions
-- of the LaTeX Project Public License, either version 1.3c of this
-- license or (at your option) any later version.  The latest version
-- of this license is in https://www.latex-project.org/lppl.txt
--
-- This work has the LPPL maintenance status 'maintained'.
-- The Current Maintainer of this work is Paul Zuurbier.
--
-- This work consists of the files numodel.dtx and numodel.ins, the
-- derived files numodel.sty, numodel-EN.def, numodel-NL.def and
-- numodel-FPEVAL.def, and the companion Lua module numodel.lua.
-- ====================================================================
-- Stores values per (prefix, variable name).  Each model (prefix)
-- has its own varlist, steps and step counter.
--
-- Usage from TeX:
--   \directlua{numodel.init_prefix("lift")}
--   \directlua{numodel.register("lift", "liftV")}
--   \directlua{numodel.init("lift")}                   -- between runs
--   \directlua{numodel.record("lift", "liftV", 3.14)}
--   \directlua{numodel.end_step("lift")}
--   \directlua{numodel.get_coords("lift", "liftT", "liftV")}
--   \directlua{numodel.get_min("lift", "liftV")}
--   \directlua{numodel.get_max("lift", "liftV")}
--   \directlua{numodel.get_step("lift", "liftV", 3)}

local M = {}
numodel = M
M.models = {}  -- prefix -> {varlist, steps, nsteps}
-- Package settings that exporters need (mirrored from \numodelsetup).
M.settings = { maxiter = 20000, blanks = "open", angles = "radians",
    engine = "lua", method = "euler" }

function M.set_setting(name, value)
    M.settings[name] = value
end

-- Settings of one model (\newmodelprefix[angles=..., engine=...,
-- maxiter=..., method=...]{p}), which win over the document setting.
-- Kept apart from M.models, which a rebuild of the model clears.
-- method (euler, rk4) has no document setting: M.settings.method stays
-- "euler", so that a model file without it always means Euler.
M.model_settings = {}
function M.set_model_setting(p, name, value)
    M.model_settings[p] = M.model_settings[p] or {}
    if name == "maxiter" then value = tonumber(value) end
    M.model_settings[p][name] = value
end
function M.model_setting(p, name)
    local s = M.model_settings[p]
    if s and s[name] ~= nil then return s[name] end
    return M.settings[name]
end
function M.copy_model_settings(from, to)
    for k, v in pairs(M.model_settings[from] or {}) do
        M.set_model_setting(to, k, v)
    end
end
-- The engine and maxiter of the last \computemodel of a model.
M.computed_with = {}
function M.set_computed_with(p, engine, maxiter)
    M.computed_with[p] = { engine = engine, maxiter = tonumber(maxiter) }
end

-- Instruction text per model (modelinstruction), detokenized as typed.
-- Not copied by \copymodel.
M.instructions = {}
function M.set_instruction(p, src) M.instructions[p] = src end
function M.get_instruction(p) return M.instructions[p] end

local function ensure(p)
    if not M.models[p] then
        M.models[p] = {varlist = {}, steps = {}, nsteps = 0}
    end
    return M.models[p]
end

function M.init_prefix(p)
    ensure(p)
end

function M.register(p, name)
    local m = ensure(p)
    m.steps[name] = {}
    m.varlist[#m.varlist + 1] = name
end

-- Reset step data for prefix p (keeps varlist, clears steps and nsteps).
function M.init(p)
    local m = M.models[p]
    if not m then return end
    for _, name in ipairs(m.varlist) do
        m.steps[name] = {}
    end
    m.nsteps = 0
    m.same_step = nil
end

function M.record(p, name, value)
    local m = M.models[p]
    if not m then return end
    local t = m.steps[name]
    if not t then return end
    t[#t + 1] = value
end

function M.end_step(p)
    local m = M.models[p]
    if not m then return end
    m.nsteps = m.nsteps + 1
end

-- Coordinates of the series yvar against xvar.  maxpoints (optional,
-- 0 or nil: all) thins a long series for plotting, by distance in the
-- plot: with both axes scaled to their range, a sample is left out when
-- it lies closer than L/maxpoints to the last sample kept, where L is
-- the length of the whole curve.  Flat stretches, where thousands of
-- samples overlap, are thinned; fast changes, where consecutive steps
-- lie apart, keep every step.  No point is invented or moved; the first
-- and the last are always kept, and the data itself is untouched.
function M.get_coords(p, xvar, yvar, maxpoints)
    local m = M.models[p]
    if not m then return end
    local xd = m.steps[xvar]
    local yd = m.steps[yvar]
    if not xd or not yd then return end
    local n = math.min(#xd, #yd)
    local keep = nil                          -- nil: keep all
    maxpoints = tonumber(maxpoints) or 0
    if maxpoints > 1 and n > maxpoints then
        local xlo, xhi, ylo, yhi = math.huge, -math.huge, math.huge, -math.huge
        for i = 1, n do
            local x, y = xd[i], yd[i]
            if x < xlo then xlo = x end
            if x > xhi then xhi = x end
            if y < ylo then ylo = y end
            if y > yhi then yhi = y end
        end
        local sx = (xhi > xlo) and 1 / (xhi - xlo) or 0
        local sy = (yhi > ylo) and 1 / (yhi - ylo) or 0
        local function dist(i, j)
            local dx, dy = (xd[i] - xd[j]) * sx, (yd[i] - yd[j]) * sy
            return math.sqrt(dx * dx + dy * dy)
        end
        local L = 0
        for i = 2, n do L = L + dist(i, i - 1) end
        local h = L / maxpoints
        if h > 0 then
            keep = { [1] = true, [n] = true }
            local last = 1
            for i = 2, n - 1 do
                if dist(i, last) >= h then keep[i] = true; last = i end
            end
        end
    end
    local parts = {}
    for i = 1, n do
        if (not keep or keep[i]) and xd[i] and yd[i] then
            parts[#parts + 1] = "(" .. M.tex_number(xd[i]) .. "," .. M.tex_number(yd[i]) .. ")"
        end
    end
    tex.sprint(table.concat(parts, " "))
end

-- First step that counts for min/max: a variable without start value
-- (an auxiliary computed by a rule) is 0 in step 0 -- nothing has
-- computed it yet, as in Coach's first table row -- so its extrema
-- start at step 1.  Not after an RK4 run (m.same_step), where step 0
-- holds the auxiliaries of the start state.
local function extrema_from(m, name, data)
    if m.same_step then return 1 end
    local meta = m.meta and m.meta[name]
    if meta and meta.value == nil and #data > 1 then return 2 end
    return 1
end

function M.get_min(p, name)
    local m = M.models[p]
    if not m then tex.sprint("inf") return end
    local data = m.steps[name]
    if not data or #data == 0 then
        tex.sprint("inf")
        return
    end
    local mn = math.huge
    for i = extrema_from(m, name, data), #data do
        local v = data[i]
        if v and v < mn then mn = v end
    end
    tex.sprint(M.tex_number(mn))
end

function M.get_max(p, name)
    local m = M.models[p]
    if not m then tex.sprint("-inf") return end
    local data = m.steps[name]
    if not data or #data == 0 then
        tex.sprint("-inf")
        return
    end
    local mx = -math.huge
    for i = extrema_from(m, name, data), #data do
        local v = data[i]
        if v and v > mx then mx = v end
    end
    tex.sprint(M.tex_number(mx))
end

-- Value of variable 'name' at step 'step' (0-based).
-- Step 0 = initial state (before the first rule application).
-- Step 1 = state after the first rule application, etc.
function M.get_step(p, name, step)
    local m = M.models[p]
    if not m then return end
    local data = m.steps[name]
    if not data then return end
    -- Non-negative step: 0-based forward index (step 0 = initial values).
    -- Negative step: index from the end (-1 = last recorded step).
    local n = #data
    local idx = step >= 0 and step + 1 or n + step + 1
    if idx < 1 or idx > n then
        tex.error(string.format(
            "numodel: \\mstep index %d out of range for variable '%s' " ..
            "(prefix '%s' has %d recorded sample%s; valid indices: " ..
            "0..%d or %d..-1)",
            step, name, p, n, n == 1 and "" or "s",
            n - 1, -n),
            { "Call \\computemodel before \\mstep, and keep the index ",
              "within the recorded range -- see \\<prefix>steps." })
        return
    end
    tex.sprint(M.tex_number(data[idx]))
end

-- Value of variable 'name' at the first recorded step where variable
-- 'at' reaches 'value', coming from the side it starts on: a quantity
-- that starts below the value (time, a rising concentration) counts
-- when it is at or above it, one that starts above it (v_y of a throw
-- at the top) when it is at or below it.  Robust against the round-off
-- of an accumulated step: t = 0.99999999 counts as 1.  Raises an error
-- when 'at' never reaches 'value'.
function M.get_at(p, name, at, value)
    local m = M.models[p]
    local data = m and m.steps[name]
    local times = m and m.steps[at]
    if not data or not times then
        tex.error("numodel: \\mstepat: unknown variable '" ..
            (data and at or name) .. "' in model '" .. p .. "'")
        return
    end
    value = tonumber(value)
    local eps = 1e-9 * math.max(1, math.abs(value))
    local first = times[1]
    local reached
    if first == nil or first < value - eps then
        reached = function(x) return x >= value - eps end
    elseif first > value + eps then
        reached = function(x) return x <= value + eps end
    else
        reached = function() return true end
    end
    for i = 1, math.min(#data, #times) do
        if reached(times[i]) then
            tex.sprint(M.tex_number(data[i]))
            return
        end
    end
    tex.error(string.format(
        "numodel: \\mstepat: '%s' never reaches %s in model '%s'" ..
        " (last value %s)", at, tostring(value), p,
        M.tex_number(times[#times])),
        { "Call \\computemodel first, and ask for a value within ",
          "the simulated range." })
end

-- --- \tablemodel ----------------------------------------------------------

-- Step list from a spec such as "0-5" or "0,1,2,10-12" (0-based steps).
function M.parse_steps(spec)
    local out = {}
    for part in (spec or ""):gmatch("[^,]+") do
        part = part:gsub("%s", "")
        local a, b = part:match("^(%d+)%-(%d+)$")
        if a then
            for i = tonumber(a), tonumber(b) do out[#out + 1] = i end
        elseif part:match("^%d+$") then
            out[#out + 1] = tonumber(part)
        end
    end
    return out
end

-- For \tablemodel: the step numbers of spec, as a TeX clist.
function M.tex_steps(spec)
    tex.sprint(table.concat(M.parse_steps(spec), ","))
end

-- Value of full variable name at step i (0-based), or nothing when
-- that step was not recorded.  With row = "state", an auxiliary
-- variable is taken from step i+1: the value computed from the state of
-- step i (see "What a step contains" in the manual).  After an RK4 run
-- (m.same_step) step i already holds that value.
function M.tex_cell(p, name, i, row)
    local m = M.models[p]
    local data = m and m.steps and m.steps[name]
    if not data then return end
    i = tonumber(i)
    if row == "state" and not m.same_step and m.meta and m.meta[name]
       and m.meta[name].type == "aux" then
        i = i + 1
    end
    local x = data[i + 1]
    if x then tex.sprint(M.tex_number(x)) end
end

-- --- name collisions ----------------------------------------------------
-- Every \mvar defines \<fullname> plus a family of accessors
-- \<fullname><suffix>; \computemodel adds \<prefix>steps.  Two
-- declarations collide when their macro names meet:
--   "model"     a variable of another model has the same full name
--               (prefix para + gX = prefix parag + X): always a bug;
--   "accessor"  the full name is another variable's accessor
--               (T + max = Tmax), or the reverse: the documented trap
--               of the manual's naming caveat.
-- check_name returns the kind and a message, or nil when the name is
-- free; \mvar turns "model" into an error and "accessor" into a
-- warning (existing documents rely on T next to Tmax).
M.accessor_suffixes = {
    "text", "unit", "unitraw", "sign", "dec", "type", "min", "max", "num",
    "qty", "pre", "gridx", "gridy", "gridxinit", "gridyinit", "alias",
    "aliasleft", "aliasright", "flowcloud", "blank",
}
M.owner = {}        -- full variable name -> prefix

function M.check_name(p, fullname)
    local o = M.owner[fullname]
    if o and o ~= p then
        return "model", "'" .. fullname .. "' is already a variable of"
            .. " model '" .. o .. "'"
    end
    for _, sfx in ipairs(M.accessor_suffixes) do
        local base = fullname:sub(1, -#sfx - 1)
        if base ~= "" and fullname:sub(-#sfx) == sfx and M.owner[base] then
            return "accessor", "'" .. fullname .. "' is also the '" ..
                sfx .. "' accessor of variable '" .. base .. "'"
        end
        if M.owner[fullname .. sfx] then
            return "accessor", "the '" .. sfx .. "' accessor of '" ..
                fullname .. "' is also variable '" .. fullname .. sfx .. "'"
        end
    end
    if fullname == p .. "steps" then
        return "accessor", "'" .. fullname .. "' is also the iteration"
            .. " count of model '" .. p .. "'"
    end
    return nil
end

-- TeX-side helpers for \mvar (results as catcode-12 strings).
function M.clash_kind(p, fullname)
    tex.sprint(-2, (M.check_name(p, fullname)) or "none")
end
function M.clash_message(p, fullname)
    local _, msg = M.check_name(p, fullname)
    tex.sprint(-2, msg or "")
end
function M.claim_name(p, fullname)
    M.owner[fullname] = M.owner[fullname] or p
end

M.rk4_reported = {}   -- prefix -> the RK4 problems already reported

-- Forget everything about model p (its declarations are replayed by
-- a rebuild, see "Declaration log" in numodel.dtx).
function M.reset_prefix(p)
    M.models[p] = nil
    M.rk4_reported[p] = nil
    ensure(p)
    for name, o in pairs(M.owner) do
        if o == p then M.owner[name] = nil end
    end
end

function M.reset()
    M.models = {}
    M.owner = {}
end

-- ====================================================================
-- Layout pipeline (Pillar A)
-- ====================================================================
-- Sole source of truth for flow-detection and auto-layout; the TeX
-- side renders the result via numodel.tex_writeback / emit_causals.
-- Term-aware flow classification (post-A4): between-flows are
-- detected by comparing normalized term-strings, so factor mismatches
-- correctly reject false positives (REFACTORNUMODEL.MD §1.5 / A4).
--
-- Per-prefix substructures populated below:
--
--   meta[name] = { type, text, gridx_init, gridy_init, decl_order,
--                  value, value_expr, unit, sigfigs, decimals }
--   rules[i]   = { target, expr, kind }
--   program[i] = { kind, target, expr, starred, text }
--                (every model row in display order; see get_model)
--   stop       = raw \mstop condition (or nil)
--   deps[target]      = { src1, src2, ... }   (declaration-order set)
--   flows.inflow[stock]        = flow_var
--   flows.outflow[stock]       = flow_var
--   flows.valve_for[var]       = stock        (var = inflow valve of stock)
--   flows.outvalve_for[var]    = stock
--   flows.between_valve[var]   = src_stock
--   flows.between_target[var]  = tgt_stock
--   flows.stock_valve[stock]   = src_stock    (stock-as-flow inflow)
--   layout[name] = { gridx, gridy, role, vpos_x, vpos_y }
--   occupied["gx,gy"] = name                  (kept as map for parity)
--   causals[i] = { src, tgt, bend, tgt_is_valve }

local function ensure_meta(p)
    local m = ensure(p)
    m.meta    = m.meta    or {}
    m.rules   = m.rules   or {}
    m.program = m.program or {}
    return m
end

function M.set_meta(p, name, opts)
    local m = ensure_meta(p)
    local prev = m.meta[name]
    local order = (prev and prev.decl_order) or (#m.varlist)
    m.meta[name] = {
        type       = opts.type or "aux",
        text       = opts.text or name,
        -- nil = automatic (no gridx/gridy key); every number, -1
        -- included, is a position.
        gridx_init = tonumber(opts.gridx),
        gridy_init = tonumber(opts.gridy),
        decl_order = order,
        -- Export data (all optional; the layout pipeline ignores them).
        -- value      = evaluated start value, nil without a start value
        -- value_expr = start value as the user wrote it (detokenized)
        -- unit       = siunitx unit as the user wrote it (detokenized)
        -- sigfigs    = significant figures (fifth \mvar argument)
        -- decimals   = \mvar[decimals=d]: shown with d decimals instead
        --              of sigfigs; nil without the key
        value      = tonumber(opts.value),
        value_expr = opts.value_expr,
        unit       = opts.unit,
        sigfigs    = tonumber(opts.sigfigs),
        decimals   = tonumber(opts.decimals),
        blank      = opts.blank and true or false,   -- \mvar[blank]
    }
end

function M.add_rule(p, target, expr, kind, starred, blank)
    local m = ensure_meta(p)
    m.rules[#m.rules + 1] = {
        target = target,
        expr   = expr or "",
        kind   = kind or "calc",
    }
    m.program[#m.program + 1] = {
        kind    = kind or "calc",
        target  = target,
        expr    = expr or "",
        starred = starred and true or false,
        blank   = blank and true or false,          -- \mrule[blank]
    }
end

-- Axis range of variable name as drawn by \diagrammodel (after
-- \calcplotdims rounding).  A variable shown in several diagrams gets
-- the union of their ranges.
function M.set_axis(p, name, lo, hi)
    local m = ensure_meta(p)
    lo, hi = tonumber(lo), tonumber(hi)
    if not (lo and hi) then return end
    m.axis = m.axis or {}
    local a = m.axis[name]
    if a then
        a.min, a.max = math.min(a.min, lo), math.max(a.max, hi)
    else
        m.axis[name] = { min = lo, max = hi }
    end
end

-- Axis range \calcplotdims (numodel-plot) would give a series from lo
-- to hi on an axis of at most cmmax cm: the range is widened to a whole
-- number of ticks of 1, 2, 2.5 or 5 times a power of ten.  Mirrors
-- \calcplotdims, so a variable that is not drawn still gets the range
-- its diagram would have.  Returns nil for an empty series or an
-- all-zero one.
function M.nice_range(lo, hi, cmmax)
    cmmax = cmmax or 10
    if not lo or not hi then return nil end
    -- A series that ran away (inf, NaN) has no axis range.
    if lo ~= lo or hi ~= hi or lo == -math.huge or hi == math.huge then
        return nil
    end
    if lo == hi then                      -- a constant: from 0 to it
        if lo == 0 then return nil end
        lo, hi = math.min(0, lo), math.max(0, hi)
    end
    local log = math.floor(math.log(hi - lo, 10))
    local S = (hi - lo) / 10^log
    local cm
    if S <= cmmax / 10 then cm = 10 * S
    elseif S <= cmmax / 5 then cm = 5 * S
    elseif S <= cmmax / 4 then cm = 4 * S
    elseif S <= cmmax / 2 then cm = 2 * S
    elseif S <= cmmax then cm = S
    else cm = S / 2 end
    local tick = S / cm * 10^log
    -- Snap tick to the decimal it stands for (0.25, not 0.2499999...).
    tick = tonumber(string.format("%.12g", tick))
    local function snap(x) return tonumber(string.format("%.12g", x)) end
    return snap(math.floor(lo / tick + 1e-9) * tick),
           snap(math.ceil(hi / tick - 1e-9) * tick)
end

-- Free-text row (\mruletext): display only, never executed.
function M.add_ruletext(p, text)
    local m = ensure_meta(p)
    m.program[#m.program + 1] = { kind = "text", text = text or "" }
end

-- Stop condition (\mstop).  Also recorded as a program row, so that
-- exporters see it at the position where it appears in \textmodel.
function M.set_stop(p, expr, blank)
    local m = ensure_meta(p)
    m.stop = expr or ""
    m.program[#m.program + 1] = { kind = "stop", expr = m.stop,
        blank = blank and true or false }
end

-- --- helpers ----------------------------------------------------------

local function var_iter(m)
    -- Walk variables in declaration order (= varlist order).
    local i = 0
    return function()
        i = i + 1
        local n = m.varlist[i]
        if n then return n, m.meta[n] end
    end
end

-- Match \name as a control sequence in a detokenized-style string.
-- After \detokenize a control word is followed by a non-letter
-- (typically a space).  Within hand-built fixture strings we accept
-- the same boundaries.  Letters = ASCII a-zA-Z (TeX default catcodes).
local function cs_in_expr(name, expr)
    -- Need non-letter after the cs.  Anchor at start or after non-letter.
    -- Lua patterns: %a = letters.  We match "\name" + (non-letter | end).
    local pat = "\\" .. name:gsub("(%W)", "%%%1")
    local s, e = expr:find(pat, 1, false)
    while s do
        local nxt = expr:sub(e + 1, e + 1)
        if nxt == "" or not nxt:match("%a") then return true end
        s, e = expr:find(pat, e + 1, false)
    end
    return false
end

-- Find first variable (declaration order) whose \name appears in term,
-- excluding the target itself, system-typed vars, and display "dt".
-- An aux or stock variable wins over a constant: when both can be the
-- flow var of a term, the rate-bearing one is the meaningful valve
-- label, not the parameter that scales it.  Falls back to the first
-- constant if no aux/stock candidate is present.
local function first_flow_var(m, target, term)
    local fallback = nil
    for name, meta in var_iter(m) do
        if name ~= target
           and meta.type ~= "system"
           and meta.text ~= "dt"
           and cs_in_expr(name, term)
        then
            if meta.type == "aux" or meta.type == "stock" then
                return name
            elseif not fallback then
                fallback = name
            end
        end
    end
    return fallback
end

-- All variables of a term (not system variables, not dt), in
-- declaration order -- the target stock too when the term uses it
-- (g*N*dt in the rule for N: the flow depends on N itself).
local function flow_vars(m, target, term)
    local out = {}
    for name, meta in var_iter(m) do
        if meta.type ~= "system" and meta.text ~= "dt"
           and cs_in_expr(name, term) then
            out[#out + 1] = name
        end
    end
    return out
end

-- Tokenize an additive expression into top-level (sign, term) pairs.
-- Parentheses, braces, and brackets are treated as opaque blocks; only
-- top-level `+`/`-` split.  The leading term has implicit "+" if the
-- expression starts without an explicit sign.  Whitespace is preserved
-- in the returned term strings; callers normalise via normalize_term.
function M._tokenize_terms(expr)
    local terms = {}
    local n = #expr
    local i = 1
    while i <= n and expr:sub(i, i):match("%s") do i = i + 1 end
    local sign = "+"
    if i <= n and (expr:sub(i, i) == "+" or expr:sub(i, i) == "-") then
        sign = expr:sub(i, i)
        i = i + 1
    end
    while i <= n do
        while i <= n and expr:sub(i, i):match("%s") do i = i + 1 end
        local start = i
        local depth = 0
        while i <= n do
            local c = expr:sub(i, i)
            if c == "(" or c == "{" or c == "[" then
                depth = depth + 1
            elseif c == ")" or c == "}" or c == "]" then
                depth = depth - 1
            elseif (c == "+" or c == "-") and depth == 0 then
                break
            end
            i = i + 1
        end
        local term = expr:sub(start, i - 1):gsub("%s+$", "")
        if term ~= "" then
            terms[#terms + 1] = { sign = sign, term = term }
        end
        if i <= n then
            sign = expr:sub(i, i)
            i = i + 1
        else
            break
        end
    end
    return terms
end

-- Strip all whitespace for term-string equality comparison.  The
-- between-flow detection requires `\X * \Dt` and `\X*\Dt` to match.
local function normalize_term(s)
    return (s:gsub("%s+", ""))
end

-- Locate the first top-level parenthesised group in `s`.  Returns
-- start, end (character indices of the matching `(` and `)`) or nil
-- if no balanced top-level pair exists.  Square brackets and braces
-- count as their own nesting level but are not unwrapped here -- only
-- `(...)` is considered for term distribution.
local function find_top_paren(s)
    local n = #s
    local i = 1
    while i <= n do
        local c = s:sub(i, i)
        if c == "(" then
            local startp = i
            local d = 1
            local j = i + 1
            while j <= n and d > 0 do
                local cj = s:sub(j, j)
                if cj == "(" then d = d + 1
                elseif cj == ")" then d = d - 1 end
                j = j + 1
            end
            if d == 0 then return startp, j - 1 end
            return nil
        end
        i = i + 1
    end
    return nil
end

-- If `term` has the shape `<before>(A op B op ...)<after>` with at
-- least one top-level `+`/`-` inside the parens, redistribute it into
-- one term per inner additive component, combining the outer `sign`
-- with each inner sign.  Otherwise the original (sign, term) is
-- returned unchanged.  Only the leftmost top-level paren-group is
-- expanded; nested or sibling groups are left alone to avoid
-- combinatorial explosion.  Mirrors hand-distributing
-- `+(A - B) * C` into `+A*C , -B*C` for flow-classification purposes
-- -- the numeric value of the term does not need to be preserved,
-- only the variables it references and their sign.
function M._distribute_paren_term(sign, term)
    local sp, ep = find_top_paren(term)
    if not sp then
        return { { sign = sign, term = term } }
    end
    local inner = term:sub(sp + 1, ep - 1)
    local inner_terms = M._tokenize_terms(inner)
    if #inner_terms < 2 then
        return { { sign = sign, term = term } }
    end
    -- Only a difference is split (an inflow and an outflow part); a
    -- sum such as (r + i)*dt is one flow.
    local mixed = false
    for _, it in ipairs(inner_terms) do
        if it.sign ~= inner_terms[1].sign then mixed = true end
    end
    if not mixed then return { { sign = sign, term = term } } end
    local before = term:sub(1, sp - 1)
    local after  = term:sub(ep + 1)
    -- Bail out if there's another paren-group on either side; the
    -- two-paren product `(A-B)*(C-D)` would need 4-way distribution.
    if before:find("(", 1, true) or after:find("(", 1, true) then
        return { { sign = sign, term = term } }
    end
    local out = {}
    for _, it in ipairs(inner_terms) do
        local combined_sign = (sign == it.sign) and "+" or "-"
        out[#out + 1] = {
            sign = combined_sign,
            term = before .. it.term .. after,
        }
    end
    return out
end

-- Split a top-level ternary `cond ? a : b`.  Returns
-- { cond, then_expr, else_expr } or nil if no top-level `?:`.
-- Parentheses/braces/brackets are opaque; nested `?:` pairs are
-- balanced so `c1 ? (c2 ? a : b) : c` returns the outermost split.
function M._split_ternary(expr)
    local n = #expr
    local depth, q_at = 0, nil
    local i = 1
    while i <= n do
        local c = expr:sub(i, i)
        if c == "(" or c == "{" or c == "[" then depth = depth + 1
        elseif c == ")" or c == "}" or c == "]" then depth = depth - 1
        elseif depth == 0 and c == "?" then q_at = i; break end
        i = i + 1
    end
    if not q_at then return nil end
    local balance, j = 1, q_at + 1
    while j <= n do
        local c = expr:sub(j, j)
        if c == "(" or c == "{" or c == "[" then depth = depth + 1
        elseif c == ")" or c == "}" or c == "]" then depth = depth - 1
        elseif depth == 0 then
            if c == "?" then balance = balance + 1
            elseif c == ":" then
                balance = balance - 1
                if balance == 0 then
                    return {
                        cond      = expr:sub(1, q_at - 1),
                        then_expr = expr:sub(q_at + 1, j - 1),
                        else_expr = expr:sub(j + 1),
                    }
                end
            end
        end
        j = j + 1
    end
    return nil
end

-- Flatten a (possibly nested) ternary into its terminal branches.
-- The condition strings are dropped: only term-bearing branches
-- contribute candidate flow terms.
function M._ternary_branches(expr)
    local s = M._split_ternary(expr)
    if not s then return { expr } end
    local out = {}
    for _, b in ipairs(M._ternary_branches(s.then_expr)) do
        out[#out + 1] = b
    end
    for _, b in ipairs(M._ternary_branches(s.else_expr)) do
        out[#out + 1] = b
    end
    return out
end

-- --- build_deps -------------------------------------------------------

function M.build_deps(p)
    local m = ensure_meta(p)
    m.deps = {}
    for _, r in ipairs(m.rules) do
        if r.kind == "calc" or r.kind == "ternary" then
            local list = {}
            for name, _ in var_iter(m) do
                if name ~= r.target and cs_in_expr(name, r.expr) then
                    list[#list + 1] = name
                end
            end
            -- Last write wins (mirrors \prop_gput for repeated targets).
            m.deps[r.target] = list
        end
    end
end

-- --- classify_flows ---------------------------------------------------
-- Term-aware flow classification.  Each stock rule is split into
-- additive terms; the self-carry term `+S` is dropped, and the
-- remaining `+T`/`-T` are treated as candidate inflow/outflow terms.
-- The flow variable for a term is the first non-system, non-dt,
-- non-target var appearing in the term (after \detokenize-style cs
-- matching).
--
-- Between-flow detection compares the *normalized term-string*, so
-- factor differences matter: `Eel = Eel - 2*P*dt` paired with
-- `Q = Q + 2*P*dt` is a between-flow; pairing it with `Q = Q + 3*P*dt`
-- is not.  Stock-as-flow detection requires either (a) the source
-- stock has no rule (truly conserved) or (b) the source rule has a
-- matching outflow term — without that, the term is not a real flow.
--
-- Single-flow-per-stock invariant: classify_flows still records at
-- most one entry per stock in `flows.inflow` / `flows.outflow`,
-- because every downstream emitter (tex_writeback, populate_occupied,
-- auto_layout) assumes one valve per stock.  Multi-flow stocks would
-- need a follow-up to lift that assumption first.

function M.classify_flows(p)
    local m = ensure_meta(p)
    m.flows = {
        inflow              = {},
        outflow             = {},
        valve_for           = {},
        -- Secondary stocks that share an inflow with the primary
        -- valve_for[fv] target.  Map: fv -> ordered list of stocks.
        -- Used by the renderer to draw a curved branch from the
        -- shared valve, sweeping over the primary stock into each
        -- additional target.  Empty when no inflow is shared.
        valve_extra_targets = {},
        outvalve_for        = {},
        -- Extra source stocks that share an outflow with the primary
        -- outvalve_for[fv] source.  Map: fv -> ordered list of stocks.
        -- Mirrors valve_extra_targets but for the outflow side: the
        -- primary is the LAST stock to claim the valve (so the valve
        -- ends up to the right of all sharing stocks); previously-
        -- registered sources are demoted to this list and rendered
        -- with a curved branch over the intermediate stocks.
        outvalve_extra_sources = {},
        between_valve       = {},
        between_target      = {},
        stock_valve         = {},
        stock_phantom_valve = {},
        -- Outflow whose rate is a stock without a matching inflow
        -- (h := h - v*dt): stock -> source stock.  A flow without any
        -- variable (V := V + 0.5*dt) has source "" here and in
        -- stock_phantom_valve, one with several ((r + i)*dt) the list
        -- "spR,spI".  Drawn as an unnamed valve beside the stock, with
        -- a causal arrow from each source.
        stock_phantom_outvalve = {},
        -- Between-flow without a variable of its own (k*A*dt in two
        -- rules): "<source>__ub" -> its variables, a comma list.  The
        -- id stands in for the flow variable in inflow, outflow,
        -- between_valve and between_target; the valve has no name and
        -- gets an arrow from each variable.  The layout holds its cell
        -- under the same id.
        unnamed_between = {},
    }
    local num_in, num_out = {}, {}
    -- Step 0: a term of a stock rule that recurs with the opposite sign
    -- in the rule of another stock is one flow between them.  Terms are
    -- compared whole, before parentheses are distributed: (A - B)*k*dt
    -- in two rules is one flow, as in the Coach export.  A term with one
    -- variable that is not a stock is left to the named between-flow of
    -- step 3.
    local paired, pair_terms = {}, {}
    do
        local raw = {}
        for _, r in ipairs(m.rules) do
            local meta = m.meta[r.target]
            if meta and meta.type == "stock"
               and (r.kind == "calc" or r.kind == "ternary") then
                local list = {}
                local branches = (r.kind == "ternary")
                    and M._ternary_branches(r.expr) or { r.expr }
                for _, br in ipairs(branches) do
                    for _, x in ipairs(M._tokenize_terms(br)) do
                        local norm = normalize_term(x.term)
                        if not (x.sign == "+"
                                and norm == "\\" .. r.target) then
                            list[#list+1] = { sign = x.sign, norm = norm,
                                              term = x.term }
                        end
                    end
                end
                raw[r.target] = list
            end
        end
        for src, _ in var_iter(m) do
            for _, o in ipairs(raw[src] or {}) do
                local vs = flow_vars(m, src, o.term)
                local named = #vs == 1 and m.meta[vs[1]].type ~= "stock"
                if o.sign == "-" and not o.taken and not named then
                    for tgt, _ in var_iter(m) do
                        for _, i in ipairs(tgt ~= src and raw[tgt] or {}) do
                            if i.sign == "+" and i.norm == o.norm
                               and not i.taken and not o.taken then
                                i.taken, o.taken = true, true
                                pair_terms[#pair_terms+1] = { src = src,
                                    tgt = tgt, list = table.concat(vs, ",") }
                                paired[src] = paired[src] or {}
                                paired[tgt] = paired[tgt] or {}
                                paired[src]["-" .. o.norm] = true
                                paired[tgt]["+" .. i.norm] = true
                            end
                        end
                    end
                end
            end
        end
    end
    -- Step 1: tokenize each stock rule, build per-stock term lists.
    -- Ternary rules contribute terms from all branches; if the same
    -- (term, fv) appears as inflow in one branch and outflow in
    -- another, inflow wins.
    local in_terms, out_terms = {}, {}
    local has_rule = {}
    for _, r in ipairs(m.rules) do
        local meta = m.meta[r.target]
        if meta and meta.type == "stock"
           and (r.kind == "calc" or r.kind == "ternary") then
            has_rule[r.target] = true
            in_terms[r.target]  = {}
            out_terms[r.target] = {}
            local self_cs = "\\" .. r.target
            local branches = (r.kind == "ternary")
                and M._ternary_branches(r.expr)
                or  { r.expr }
            local in_set, in_order   = {}, {}
            local out_set, out_order = {}, {}
            for _, br in ipairs(branches) do
                for _, raw in ipairs(M._tokenize_terms(br)) do
                    local in_pair = paired[r.target] and paired[r.target][
                        raw.sign .. normalize_term(raw.term)]
                    for _, t in ipairs(in_pair and {} or
                            M._distribute_paren_term(raw.sign, raw.term)) do
                        local norm = normalize_term(t.term)
                        if not (t.sign == "+" and norm == self_cs) then
                            local fv = first_flow_var(m, r.target, t.term)
                            local vs = flow_vars(m, r.target, t.term)
                            if not fv or #vs >= 2 then
                                -- no variable (a number), or several --
                                -- the stock itself counts (g*N*dt): an
                                -- unnamed valve with arrows from those
                                -- variables
                                local list = table.concat(vs, ",")
                                if t.sign == "+" then num_in[r.target] = list
                                else num_out[r.target] = list end
                                fv = nil
                            end
                            if fv then
                                local key = norm .. "|" .. fv
                                if t.sign == "+" then
                                    if not in_set[key] then
                                        in_set[key] = { term = norm, fv = fv,
                                                        used = false }
                                        in_order[#in_order+1] = key
                                    end
                                else
                                    if not out_set[key] then
                                        out_set[key] = { term = norm, fv = fv,
                                                         used = false }
                                        out_order[#out_order+1] = key
                                    end
                                end
                            end
                        end
                    end
                end
            end
            -- Inflow wins: drop outflow entries that collide with inflow.
            for _, key in ipairs(in_order) do
                in_terms[r.target][#in_terms[r.target]+1] = in_set[key]
            end
            for _, key in ipairs(out_order) do
                if not in_set[key] then
                    out_terms[r.target][#out_terms[r.target]+1] = out_set[key]
                end
            end
        end
    end
    -- Step 2: inflow → valve_for / stock_valve.  Factor-aware:
    -- stock-as-flow only when the source stock has a matching
    -- outflow term (the conserved-quantity interpretation: a between
    -- flow exists only when the increase of one stock is caused by
    -- the decrease of another).  Source stocks with no rule are
    -- treated as exogenous and pass through.  Failed stock-as-flow
    -- drops the inflow entirely so that build_deps emits a regular
    -- causal arrow.
    for tgt, _ in var_iter(m) do
        local ins = in_terms[tgt]
        if ins then
            for _, in_t in ipairs(ins) do
                local fv = in_t.fv
                local fmeta = m.meta[fv]
                if fmeta and fmeta.type == "stock" then
                    local matched = false
                    if has_rule[fv] then
                        for _, out_t in ipairs(out_terms[fv]) do
                            if not out_t.used and out_t.term == in_t.term then
                                out_t.used = true
                                matched = true
                                break
                            end
                        end
                    end
                    -- stock_valve = conserved-quantity between-flow: source
                    -- stock has a matching outflow term, so the inflow
                    -- arrow may attach to it directly.
                    -- stock_phantom_valve = source stock acts as a rate
                    -- factor without a matching outflow; render with a
                    -- cloud-fed inflow valve, source linked via causal.
                    if matched then
                        m.flows.stock_valve[tgt] = fv
                    else
                        m.flows.stock_phantom_valve[tgt] = fv
                    end
                    m.flows.inflow[tgt] = fv
                    in_t.used = true
                else
                    local current = m.flows.valve_for[fv]
                    if current and current ~= tgt then
                        -- Shared inflow: tgt becomes a secondary
                        -- target on the existing valve for fv.  The
                        -- renderer draws a curved branch from the
                        -- valve, sweeping over the primary stock to
                        -- this one.
                        local extras = m.flows.valve_extra_targets[fv]
                        if not extras then
                            extras = {}
                            m.flows.valve_extra_targets[fv] = extras
                        end
                        local seen = false
                        for _, x in ipairs(extras) do
                            if x == tgt then seen = true; break end
                        end
                        if not seen then extras[#extras+1] = tgt end
                        m.flows.inflow[tgt] = fv
                    else
                        m.flows.valve_for[fv] = tgt
                        m.flows.inflow[tgt]   = fv
                    end
                    in_t.used = true
                end
            end
        end
    end
    -- Step 3: outflow → outvalve_for or between (term + fv match).
    -- Always record outflow[src] = fv even when fv is a stock,
    -- mirroring the previous code path so contrived rules with stock
    -- flow-vars still surface in the outflow map.
    for src, _ in var_iter(m) do
        local outs = out_terms[src]
        if outs then
            for _, out_t in ipairs(outs) do
                if not out_t.used then
                    local fv = out_t.fv
                    local fmeta = m.meta[fv]
                    local prev_out = m.flows.outflow[src]
                    if fmeta and fmeta.type == "stock" then
                        m.flows.stock_phantom_outvalve[src] = fv
                    else
                        m.flows.outflow[src] = fv
                    end
                    if fmeta and fmeta.type ~= "stock" then
                        local already = m.flows.valve_for[fv]
                        local between = m.flows.between_valve[fv]
                        -- Does the stock have an inflow with this term?
                        local function same_term(stock)
                            for _, in_t in ipairs(in_terms[stock] or {}) do
                                if in_t.fv == fv
                                   and in_t.term == out_t.term then
                                    return true
                                end
                            end
                            return false
                        end
                        -- The variable already is the valve of another
                        -- flow, with another factor (E - 2*P*dt next to
                        -- Q + 3*P*dt): this flow is not that valve, so
                        -- it gets an unnamed valve and an arrow from it.
                        local function unnamed()
                            m.flows.outflow[src] = prev_out
                            m.flows.stock_phantom_outvalve[src] = fv
                        end
                        if already and already ~= src
                           and same_term(already) then
                            m.flows.between_valve[fv]  = src
                            m.flows.between_target[fv] = already
                            m.flows.valve_for[fv]      = nil
                        elseif already then
                            unnamed()
                        elseif between and between ~= src then
                            if same_term(m.flows.between_target[fv]) then
                                -- A second source of a between-flow
                                -- shares its valve.
                                local xs =
                                    m.flows.outvalve_extra_sources[fv]
                                if not xs then
                                    xs = {}
                                    m.flows.outvalve_extra_sources[fv] = xs
                                end
                                xs[#xs+1] = src
                            else
                                unnamed()
                            end
                        else
                            local prev = m.flows.outvalve_for[fv]
                            if prev and prev ~= src then
                                -- Shared outflow: the new src becomes
                                -- primary (so the valve is placed to
                                -- the right of the last-declared
                                -- source), and the previously-claimed
                                -- source is demoted to extras --
                                -- rendered with a curved arrow over
                                -- the intervening stocks.
                                local xs =
                                    m.flows.outvalve_extra_sources[fv]
                                if not xs then
                                    xs = {}
                                    m.flows.outvalve_extra_sources[fv] = xs
                                end
                                local seen = false
                                for _, x in ipairs(xs) do
                                    if x == prev then
                                        seen = true; break
                                    end
                                end
                                if not seen then xs[#xs+1] = prev end
                            end
                            m.flows.outvalve_for[fv] = src
                        end
                    end
                    out_t.used = true
                end
            end
        end
    end
    -- The paired terms of step 0, when both stocks have that side free
    -- (one valve per side and stock); otherwise each keeps a valve of
    -- its own, as step 4 gives them.
    do
        local F = m.flows
        for _, pr in ipairs(pair_terms) do
            local s, d = pr.src, pr.tgt
            if not F.inflow[d] and not F.stock_phantom_valve[d]
               and not F.outflow[s] and not F.stock_phantom_outvalve[s] then
                local id = s .. "__ub"
                F.unnamed_between[id] = pr.list
                F.inflow[d], F.outflow[s] = id, id
                F.between_valve[id], F.between_target[id] = s, d
            else
                num_in[d]  = num_in[d]  or pr.list
                num_out[s] = num_out[s] or pr.list
            end
        end
    end
    -- Step 4: flows without a variable, when the stock has no other
    -- flow on that side (one valve per side and stock).
    for name, _ in var_iter(m) do
        if num_in[name] and not m.flows.inflow[name]
           and not m.flows.stock_phantom_valve[name] then
            m.flows.stock_phantom_valve[name] = num_in[name]
        end
        if num_out[name] and not m.flows.outflow[name]
           and not m.flows.stock_phantom_outvalve[name] then
            m.flows.stock_phantom_outvalve[name] = num_out[name]
        end
    end
end

-- --- populate_occupied + auto_layout ---------------------------------
-- Mirrors \__numodel_populate_occupied: + \__numodel_auto_layout: 1:1.

-- The grid cells a position takes, per axis.  A fixed position need
-- not be a whole number: 1.0 up to 1.25 takes cell 1, from 1.25 up to
-- 1.75 cells 1 and 2, from 1.75 cell 2.  An element drawn there then
-- keeps at least three quarters of a column from automatic elements.
function M.grid_cells(v)
    local lo = math.floor(v)
    local f = v - lo
    if f < 0.25 then return { lo } end
    if f > 0.75 then return { lo + 1 } end
    return { lo, lo + 1 }
end

local function cell_key(x, y) return string.format("%d,%d", x, y) end

local function occupy(m, gx, gy, name)
    for _, x in ipairs(M.grid_cells(gx)) do
        for _, y in ipairs(M.grid_cells(gy)) do
            m.occupied[cell_key(x, y)] = name
        end
    end
end

-- A number for TeX: a whole number without decimals, else as short as
-- it is exact enough.
local function tex_coord(v)
    if v == math.floor(v) then return string.format("%d", v) end
    return string.format("%.6g", v)
end

local function set_layout(m, name, gx, gy, role)
    local L = m.layout[name] or {}
    L.gridx = gx; L.gridy = gy
    if role then L.role = role end
    m.layout[name] = L
end

local function set_valve_pos(m, keep_natural, name, gx, gy)
    -- Mirrors \__numodel_set_valve_pos:nn
    gy = gy or 0
    if keep_natural and not name:find("__ub$") then
        local L = m.layout[name] or {}
        L.vpos_x = gx; L.vpos_y = gy
        m.layout[name] = L
        occupy(m, gx, gy, name .. "__v")
    else
        set_layout(m, name, gx, gy)
        m.layout[name].placed = true
        occupy(m, gx, gy, name)
    end
end

-- Fixed positions on the same spot: two fixed variables, or a fixed
-- variable where a valve of a fixed stock goes.  Less than 3/4 of a
-- cell apart in both directions counts (automatic elements keep at
-- least that distance).  Recorded in m.overlaps ({ x, y, a, b }: the
-- spot and the two elements, as layout names) and reported by
-- auto_layout; drawn as asked.
local function note_overlap(m, gx, gy, what)
    for _, f in ipairs(m.fixed_spots) do
        if math.abs(f.x - gx) < 0.75 and math.abs(f.y - gy) < 0.75 then
            m.overlaps[#m.overlaps + 1] = { x = gx, y = gy, a = f.id, b = what }
            break
        end
    end
    m.fixed_spots[#m.fixed_spots + 1] = { id = what, x = gx, y = gy }
end

local function valve_unplaced(m, keep_natural, name)
    if keep_natural and not name:find("__ub$") then
        return (m.layout[name] or {}).vpos_x == nil
    else
        local L = m.layout[name] or {}
        return not L.placed and L.gridx == nil
    end
end

function M.populate_occupied(p)
    local m = ensure_meta(p)
    m.occupied = {}
    m.layout   = {}
    m.overlaps = {}
    m.fixed_spots = {}
    -- Reset layout to user-supplied gridx/gridy (mirrors gridxinit copy
    -- at the top of \__numodel_build_graphic).  A variable with gridx
    -- but no gridy goes on the row of its type.
    local natural_row = { stock = 0, aux = 1, constant = 2 }
    for name, meta in var_iter(m) do
        local gy = meta.gridy_init
        if meta.gridx_init ~= nil and gy == nil then
            gy = natural_row[meta.type] or gy
        end
        m.layout[name] = { gridx = meta.gridx_init, gridy = gy }
        -- A fixed variable has the role of its type, as an automatic
        -- one gets when it is placed (a valve role follows at the end).
        if meta.gridx_init ~= nil and natural_row[meta.type] then
            m.layout[name].role = meta.type
        end
    end
    -- Register every non-system var whose user gridx is set.
    for name, meta in var_iter(m) do
        if meta.type ~= "system" and meta.gridx_init ~= nil then
            note_overlap(m, meta.gridx_init, m.layout[name].gridy, name)
            occupy(m, meta.gridx_init, m.layout[name].gridy, name)
        end
    end
end

-- Shift every auto-placed element whose y-coordinate is at or above
-- `threshold` up, then rebuild the corresponding entries in m.occupied.
-- Used by auto_layout when the gridmaxx wrap threshold is exceeded.
-- Normally one row; more when an element would land on a fixed
-- variable or a reservation around one, so that a row stays together
-- and nothing overlaps.  With `role` only the variables placed with
-- that role move (the auxiliaries or constants on their own rows, not
-- a return valve on the same row).
local function shift_up_at_or_above(m, threshold, role)
    local items = {}
    local function add(x, y, marker, set)
        if y >= threshold then
            items[#items + 1] = { x = x, y = y, marker = marker, set = set }
        end
    end
    for _, name in ipairs(m.varlist) do
        local meta = m.meta and m.meta[name]
        local L = m.layout[name]
        if L and meta and meta.gridx_init == nil then
            if L.gridx and L.gridy
               and (not role or L.role == role) then
                add(L.gridx, L.gridy, name,
                    function(v) L.gridy = v end)
            end
            if not role then
                if L.vpos_x and L.vpos_y then
                    add(L.vpos_x, L.vpos_y, name .. "__v",
                        function(v) L.vpos_y = v end)
                end
                if L.sv_gridx then
                    add(L.sv_gridx, L.sv_gridy or 0, name .. "__sv",
                        function(v) L.sv_gridy = v end)
                end
                if L.so_gridx then
                    add(L.so_gridx, L.so_gridy or 0, name .. "__so",
                        function(v) L.so_gridy = v end)
                end
                local function return_cells(R, marker)
                    if R.rv_lo then
                        for x = R.rv_lo, R.rv_hi do
                            add(x, R.rv_y, marker .. "__rv",
                                function(v) R.rv_y = v end)
                        end
                    end
                end
                return_cells(L, name)
                local U = m.layout[name .. "__ub"]
                if U and U.gridx then
                    add(U.gridx, U.gridy, name .. "__ub",
                        function(v) U.gridy = v end)
                    return_cells(U, name .. "__ub")
                end
            end
        end
    end
    local function key(x, y) return string.format("%d,%d", x, y) end
    local moving = {}
    for _, it in ipairs(items) do moving[key(it.x, it.y)] = true end
    local delta = 1
    while true do
        local free = true
        for _, it in ipairs(items) do
            local k = key(it.x, it.y + delta)
            if m.occupied[k] and not moving[k] then free = false end
        end
        if free then break end
        delta = delta + 1
    end
    for _, it in ipairs(items) do
        local k = key(it.x, it.y)
        if m.occupied[k] == it.marker then m.occupied[k] = nil end
    end
    for _, it in ipairs(items) do
        it.set(it.y + delta)
        m.occupied[key(it.x, it.y + delta)] = it.marker
    end
end

function M.auto_layout(p, diagram_style, max_gridx)
    diagram_style = diagram_style or "tight"
    max_gridx = tonumber(max_gridx) or 0
    local wrap = max_gridx > 0
    local m = ensure_meta(p)
    local F = m.flows
    local keep_natural = (diagram_style == "forrester")
                      or (diagram_style == "edu")

    -- Count auto vars per type, on their own rows.
    local const_count, aux_count = 0, 0
    for name, meta in var_iter(m) do
        if meta.gridx_init == nil
           and (meta.type == "constant" or meta.type == "aux") then
            local is_valve = F.valve_for[name] or F.outvalve_for[name]
                          or F.between_valve[name]
            if keep_natural or not is_valve then
                if meta.type == "constant" then
                    const_count = const_count + 1
                else
                    aux_count = aux_count + 1
                end
            end
        end
    end

    -- Skip cells already occupied by manually-placed vars.
    local function next_free(gx, gy)
        while m.occupied[string.format("%d,%d", gx, gy)] do
            gx = gx + 1
        end
        return gx
    end

    -- 0b. Reserve neighbour cells of manually-positioned stocks for
    -- their inflow / outflow valves so that the automatic elements
    -- below don't claim those cells.  Step 4 (manual stocks) overwrites
    -- the placeholder with the real valve marker.
    local function reserve(gx, gy, marker)
        for _, x in ipairs(M.grid_cells(gx)) do
            for _, y in ipairs(M.grid_cells(gy)) do
                local key = cell_key(x, y)
                if not m.occupied[key] then m.occupied[key] = marker end
            end
        end
    end
    for name, meta in var_iter(m) do
        if meta.type == "stock" and meta.gridx_init ~= nil then
            local sgx, sgy = meta.gridx_init, m.layout[name].gridy
            if F.inflow[name] or F.stock_phantom_valve[name] then
                reserve(sgx - 1, sgy, name .. "__inreserve")
            end
            if F.outflow[name] or F.stock_phantom_outvalve[name] then
                reserve(sgx + 1, sgy, name .. "__outreserve")
            end
        end
    end

    -- Walk back from S through any between-flow that ends at S to
    -- find the head of the chain.  Stops at a stock that has no
    -- between-inflow, or at a manually placed predecessor (chain
    -- placement only spans auto stocks).  In a closed loop the stock
    -- we started from is the head: the first declared stock of the
    -- loop, because stocks are taken in declaration order.
    local function chain_head(S0)
        local S = S0
        local seen = { [S] = true }
        while true do
            local ifv = F.inflow[S]
            if not ifv then return S end
            local pred = F.between_valve[ifv]
            if not pred or F.between_target[ifv] ~= S
               or F.outflow[pred] ~= ifv then
                return S
            end
            if seen[pred] then return S0 end
            local pmeta = m.meta[pred]
            if not pmeta or pmeta.gridx_init ~= nil then return S end
            seen[pred] = true
            S = pred
        end
    end

    -- Build the between-flow chain starting at `head`, walking forward
    -- through outflow → between_valve → between_target.  All members
    -- are auto-placed stocks; a manual link breaks the chain, and so
    -- does the flow that closes a loop.
    local function build_chain(head)
        local chain = { head }
        local seen = { [head] = true }
        local cur = head
        while true do
            local ofv = F.outflow[cur]
            if not ofv or F.between_valve[ofv] ~= cur then break end
            local nxt = F.between_target[ofv]
            if not nxt or seen[nxt] then break end
            local nmeta = m.meta[nxt]
            if not nmeta or nmeta.gridx_init ~= nil then break end
            chain[#chain+1] = nxt
            seen[nxt] = true
            cur = nxt
        end
        return chain
    end

    -- The flow that closes a chain into a loop runs back from the last
    -- stock to the first.  It is a return flow: its valve goes on the
    -- row above the chain.  Map: flow variable -> true.
    F.return_flow = {}
    local function closing_flow(chain)
        local ofv = F.outflow[chain[#chain]]
        if ofv and #chain >= 2
           and F.between_valve[ofv] == chain[#chain]
           and F.between_target[ofv] == chain[1] then
            return ofv
        end
        return nil
    end
    do
        local done = {}
        for name, meta in var_iter(m) do
            if meta.type == "stock" and meta.gridx_init == nil
               and not done[name] then
                local chain = build_chain(chain_head(name))
                for _, s in ipairs(chain) do done[s] = true end
                local fv = closing_flow(chain)
                if fv then F.return_flow[fv] = true end
            end
        end
    end

    -- Width (in grid cells) of a between-flow chain on row 0.  Each
    -- chain member contributes one stock cell; the n-1 between valves
    -- between them are shared (counted once).  The head can have a
    -- non-chain inflow valve / phantom valve in front, the tail can
    -- have a non-between outflow valve behind.
    local function chain_width(chain)
        local n  = #chain
        local s1 = chain[1]
        local sn = chain[n]
        local w  = n + (n - 1)  -- stocks + shared between valves
        local sv = F.stock_valve[s1] or F.stock_phantom_valve[s1]
        if sv then
            w = w + 1
        else
            local ifv = F.inflow[s1]
            if ifv and not F.return_flow[ifv]
               and valve_unplaced(m, keep_natural, ifv) then
                w = w + 1
            end
        end
        local ofv = F.outflow[sn]
        if ofv and not F.between_valve[ofv]
           and valve_unplaced(m, keep_natural, ofv)
           -- Shared outflow: only the primary's chain owns the valve
           -- cell; extras render with a curved branch and add nothing
           -- to the chain width.
           and (F.outvalve_for[ofv] == sn
                or F.outvalve_for[ofv] == nil) then
            w = w + 1
        end
        if F.stock_phantom_outvalve[sn] then w = w + 1 end
        return w
    end

    -- Emit a one-line warning to the LaTeX log + stderr.  Used when a
    -- block is wider than gridmaxx -- we keep it on a single row anyway
    -- because splitting it would break the continuous flow arrow.
    local function warn_oversized_chain(chain, total_w)
        local msg = string.format(
            "stock%s {%s} with %s valves needs %d columns, " ..
            "exceeds gridmaxx=%d; kept on one row anyway.",
            #chain > 1 and "s" or "", table.concat(chain, ","),
            #chain > 1 and "their" or "its", total_w, max_gridx)
        if texio and texio.write_nl then
            texio.write_nl("Package numodel Warning: " .. msg)
        else
            io.stderr:write("[numodel] " .. msg .. "\n")
        end
    end

    -- 1. Stocks + valves on row 0, first of all: the return valves take
    -- cells on the row above, which the auxiliaries must skip, and with
    -- gridmaxx the stocks decide on which row the auxiliaries start.
    -- Stocks linked by a between-flow are placed together as one chain
    -- so the continuous between-flow arrow stays straight.
    local cursor = 0
    -- On trial (strict) a chain must fit as one block: every cell free.
    local strict, strict_ok = false, true
    local function take(gx)
        if strict then
            if m.occupied[cell_key(gx, 0)] then strict_ok = false end
            return gx
        end
        return next_free(gx, 0)
    end
    local function place_stock(s)
        local sv = F.stock_valve[s] or F.stock_phantom_valve[s]
        if sv then
            cursor = take(cursor)
            occupy(m, cursor, 0, s .. "__sv")
            local L = m.layout[s] or {}
            L.sv_gridx = cursor
            m.layout[s] = L
            cursor = cursor + 1
        else
            local ifv = F.inflow[s]
            if ifv and not F.return_flow[ifv]
               and valve_unplaced(m, keep_natural, ifv) then
                cursor = take(cursor)
                set_valve_pos(m, keep_natural, ifv, cursor)
                cursor = cursor + 1
            end
        end
        cursor = take(cursor)
        set_layout(m, s, cursor, 0, "stock")
        occupy(m, cursor, 0, s)
        cursor = cursor + 1
        local ofv = F.outflow[s]
        if ofv and not F.return_flow[ofv]
           and valve_unplaced(m, keep_natural, ofv) then
            -- For a shared outflow, only the designated primary
            -- source places the valve (so it lands to the right of
            -- the last-declared source).  Extras leave it for the
            -- primary's place_stock call to handle.
            local is_primary = (F.outvalve_for[ofv] == s)
                            or  F.between_valve[ofv] == s
                            or (F.outvalve_for[ofv] == nil
                                and F.between_valve[ofv] == nil)
            if is_primary then
                cursor = take(cursor)
                set_valve_pos(m, keep_natural, ofv, cursor)
                cursor = cursor + 1
            end
        end
        if F.stock_phantom_outvalve[s] then
            cursor = take(cursor)
            occupy(m, cursor, 0, s .. "__so")
            local L = m.layout[s] or {}
            L.so_gridx = cursor
            m.layout[s] = L
            cursor = cursor + 1
        end
    end
    -- The return valve of a closed chain: the middle cell of the row
    -- above.  The pipe runs between the inner top corners of the outer
    -- stocks, so it also claims the other cells between them; the cells
    -- above those two stocks stay free.
    local function place_return(fv, lo, hi, y)
        local mid, row = (lo + hi) // 2, y + 1
        if valve_unplaced(m, keep_natural, fv) then
            set_valve_pos(m, keep_natural, fv, mid, row)
        end
        local L = m.layout[fv] or {}
        L.rv_lo, L.rv_hi, L.rv_y = lo + 1, hi - 1, row
        m.layout[fv] = L
        for x = lo + 1, hi - 1 do
            if x ~= mid then reserve(x, row, fv .. "__rv") end
        end
    end
    -- Open flow ends: an inflow from outside (a cloud or a loose pipe
    -- end) or an outflow to outside.  An open outflow and an open
    -- inflow that face each other on one row need an empty column
    -- between their valves, or the two pipes read as one flow.  Derived
    -- from the placement so far (a fixed stock whose valves are not
    -- placed yet: next to it).  Lists of { x, y, k }.
    local function valve_cell(fv)
        local L = m.layout[fv]
        if not L then return nil end
        if keep_natural and not fv:find("__ub$") then
            return L.vpos_x, L.vpos_y or 0
        end
        return L.gridx, L.gridy
    end
    local function open_ends()
        local ins, outs = {}, {}
        local function add(list, kind, x, y)
            if x and y then
                list[#list + 1] = { x = x, y = y,
                                    k = kind .. tex_coord(x) .. "," .. tex_coord(y) }
            end
        end
        for name, meta in var_iter(m) do
            local L = m.layout[name]
            if meta.type == "stock" and L and L.gridx and L.gridy then
                local fixed = meta.gridx_init ~= nil
                local gx, gy = L.gridx, L.gridy
                if F.stock_valve[name] or F.stock_phantom_valve[name] then
                    if L.sv_gridx then add(ins, "i", L.sv_gridx, L.sv_gridy or gy)
                    elseif fixed then add(ins, "i", gx - 1, gy) end
                else
                    local ifv = F.inflow[name]
                    if ifv and not F.return_flow[ifv]
                       and F.between_target[ifv] ~= name
                       and (F.valve_for[ifv] == name
                            or F.valve_for[ifv] == nil) then
                        local vx, vy = valve_cell(ifv)
                        if vx and vy then add(ins, "i", vx, vy)
                        elseif fixed then add(ins, "i", gx - 1, gy) end
                    end
                end
                local next_x = gx + 1
                local ofv = F.outflow[name]
                if ofv and not F.return_flow[ofv]
                   and (F.outvalve_for[ofv] == name
                        or F.between_valve[ofv] == name
                        or (F.outvalve_for[ofv] == nil
                            and F.between_valve[ofv] == nil)) then
                    if F.between_valve[ofv] == nil then
                        local vx, vy = valve_cell(ofv)
                        if vx and vy then add(outs, "o", vx, vy)
                        elseif fixed then add(outs, "o", gx + 1, gy) end
                    end
                    next_x = next_x + 1
                end
                if F.stock_phantom_outvalve[name] then
                    if L.so_gridx then add(outs, "o", L.so_gridx, L.so_gridy or gy)
                    elseif fixed then add(outs, "o", next_x, gy) end
                end
            end
        end
        return ins, outs
    end
    -- An open outflow at o and an open inflow at i face each other
    -- without an empty column between them.
    local function facing(o, i)
        local d = i.x - o.x
        return d > 0 and d < 2 - 1e-9 and math.abs(i.y - o.y) < 0.75
    end
    local function copy_state()
        local layout, occupied = {}, {}
        for k, L in pairs(m.layout) do
            local c = {}
            for a, b in pairs(L) do c[a] = b end
            layout[k] = c
        end
        for k, v in pairs(m.occupied) do occupied[k] = v end
        return layout, occupied
    end
    -- Does the chain fit as one block from column x on row 0?  Placed on
    -- trial and undone.
    local function fits(chain, x)
        local saved_layout, saved_occupied = copy_state()
        local saved_cursor = cursor
        local ins0, outs0 = open_ends()
        strict, strict_ok, cursor = true, true, x
        for _, s in ipairs(chain) do place_stock(s) end
        local ok = strict_ok
        if ok then
            local old = {}
            for _, e in ipairs(ins0) do old[e.k] = true end
            for _, e in ipairs(outs0) do old[e.k] = true end
            local ins, outs = open_ends()
            for _, i in ipairs(ins) do
                for _, o in ipairs(outs) do
                    if (not old[i.k] or not old[o.k]) and facing(o, i) then
                        ok = false
                    end
                end
            end
        end
        strict = false
        m.layout, m.occupied, cursor = saved_layout, saved_occupied, saved_cursor
        return ok
    end
    local function find_block(chain, from)
        for x = from, from + 1000 do
            if fits(chain, x) then return x end
        end
        return from
    end
    local function stock_phase(first)
        cursor = first
        local placed_stocks = {}
        for name, meta in var_iter(m) do
            if meta.gridx_init == nil and meta.type == "stock"
               and not placed_stocks[name] then
                local chain   = build_chain(chain_head(name))
                local total_w = chain_width(chain)
                local closing = closing_flow(chain)
                if wrap and total_w > max_gridx then
                    warn_oversized_chain(chain, total_w)
                end
                -- A chain is placed as one block, so that nothing comes
                -- between its stocks and valves, and not with an open
                -- inflow right after an open outflow.
                local x = find_block(chain, cursor)
                -- A chain with a return flow starts a row of its own:
                -- the row above it must be free for the return valve,
                -- so one more row stays open.
                if wrap and cursor > 0
                   and (closing or x + total_w > max_gridx) then
                    shift_up_at_or_above(m, 0)
                    if closing then shift_up_at_or_above(m, 1) end
                    x = find_block(chain, 0)
                end
                cursor = x
                for _, s in ipairs(chain) do
                    place_stock(s)
                    placed_stocks[s] = true
                end
                if closing then
                    place_return(closing, m.layout[chain[1]].gridx,
                        m.layout[chain[#chain]].gridx, 0)
                end
            end
        end
    end
    -- Without wrapping the stock row ends under the last constant.  How
    -- wide the row is follows from placing it once, on trial: that
    -- counts shared valves once and includes the empty columns.
    local first = 0
    if not wrap and const_count > 0 then
        local saved_layout, saved_occupied = {}, {}
        for k, L in pairs(m.layout) do
            local copy = {}
            for a, b in pairs(L) do copy[a] = b end
            saved_layout[k] = copy
        end
        for k, v in pairs(m.occupied) do saved_occupied[k] = v end
        stock_phase(0)
        local width = cursor
        m.layout, m.occupied = saved_layout, saved_occupied
        first = math.max(const_count, width) - width
    end
    stock_phase(first)

    -- The first row above the stocks; a return valve there means it is
    -- not empty.
    local base = 1
    for name, meta in var_iter(m) do
        local L = m.layout[name]
        if meta.gridx_init == nil and meta.type == "stock"
           and L.gridy and L.gridy + 1 > base then
            base = L.gridy + 1
        end
    end
    local row_taken = false
    for fv in pairs(F.return_flow) do
        local L = m.layout[fv]
        if L and L.rv_y and L.rv_y >= base then row_taken = true end
    end

    -- 2. Aux on the row above the stocks.  Centred relative to the
    -- constants row when gridmaxx wrapping is off; cursor 0 when wrap
    -- is active so the per-row fill is predictable.
    cursor = wrap and 0 or math.max(0,
        (const_count - aux_count + 1) // 2)
    local top = base - 1
    for name, meta in var_iter(m) do
        if meta.type == "aux" and meta.gridx_init == nil then
            local place_high = keep_natural
                or not (F.valve_for[name] or F.outvalve_for[name]
                        or F.between_valve[name])
            if place_high then
                cursor = next_free(cursor, base)
                if wrap and cursor >= max_gridx then
                    shift_up_at_or_above(m, base, "aux")
                    top = top + 1
                    cursor = next_free(0, base)
                end
                set_layout(m, name, cursor, base, "aux")
                occupy(m, cursor, base, name)
                cursor = cursor + 1
                if top < base then top = base end
            end
        end
    end

    -- 3. Constants on the row above the auxiliaries -- on the first row
    -- above the stocks when no aux occupies it and no return valve does,
    -- so the diagram never contains an empty row.
    local const_y = (aux_count > 0) and (top + 1)
                 or (row_taken and base + 1 or base)
    cursor = 0
    for name, meta in var_iter(m) do
        if meta.type == "constant" and meta.gridx_init == nil then
            local place_high = keep_natural
                or not (F.valve_for[name] or F.outvalve_for[name]
                        or F.between_valve[name])
            if place_high then
                cursor = next_free(cursor, const_y)
                if wrap and cursor >= max_gridx then
                    shift_up_at_or_above(m, const_y, "constant")
                    cursor = next_free(0, const_y)
                end
                set_layout(m, name, cursor, const_y, "constant")
                occupy(m, cursor, const_y, name)
                cursor = cursor + 1
            end
        end
    end

    -- 3b. A between-flow from a stock back to a stock on its left, on
    -- the same row, is a return flow too, when the stocks are fixed (as
    -- an export with positions=fixed writes them): its valve goes on the
    -- row above, as for a closed chain.
    for name, meta in var_iter(m) do
        local fv = meta.type == "stock" and F.outflow[name]
        local tgt = fv and F.between_valve[fv] == name
                    and F.between_target[fv]
        if tgt and not F.return_flow[fv] then
            local Ls, Lt = m.layout[name], m.layout[tgt]
            local placed = function(L)
                return L and L.gridx ~= nil
            end
            if placed(Ls) and placed(Lt) and Ls.gridy == Lt.gridy
               and Ls.gridx > Lt.gridx then
                F.return_flow[fv] = true
                place_return(fv, Lt.gridx, Ls.gridx, Ls.gridy)
            end
        end
    end

    -- How set_valve_pos marks the cell of the valve of flow fv.
    local function valve_id(fv)
        if keep_natural and not fv:find("__ub$") then return fv .. "__v" end
        return fv
    end

    -- 4. Valves for stocks with manual gridx, on the same terms as for
    -- automatic stocks: a shared valve goes with its primary stock, and
    -- an unnamed outflow valve after a named one.
    for name, meta in var_iter(m) do
        if meta.type == "stock" and meta.gridx_init ~= nil then
            local stock_gx = m.layout[name].gridx
            local stock_gy = m.layout[name].gridy
            local sv = F.stock_valve[name] or F.stock_phantom_valve[name]
            if sv then
                local gx = stock_gx - 1
                note_overlap(m, gx, stock_gy, name .. "__sv")
                occupy(m, gx, stock_gy, name .. "__sv")
                local L = m.layout[name] or {}
                L.sv_gridx = gx
                L.sv_gridy = stock_gy
                m.layout[name] = L
            else
                local ifv = F.inflow[name]
                if ifv and not F.return_flow[ifv]
                   and valve_unplaced(m, keep_natural, ifv)
                   and (F.valve_for[ifv] == name
                        or F.between_target[ifv] == name
                        or (F.valve_for[ifv] == nil
                            and F.between_target[ifv] == nil)) then
                    note_overlap(m, stock_gx - 1, stock_gy, valve_id(ifv))
                    set_valve_pos(m, keep_natural, ifv,
                                  stock_gx - 1, stock_gy)
                end
            end
            local ofv = F.outflow[name]
            local next_x = stock_gx + 1
            if ofv and not F.return_flow[ofv]
               and (F.outvalve_for[ofv] == name
                    or F.between_valve[ofv] == name
                    or (F.outvalve_for[ofv] == nil
                        and F.between_valve[ofv] == nil)) then
                if valve_unplaced(m, keep_natural, ofv) then
                    note_overlap(m, next_x, stock_gy, valve_id(ofv))
                    set_valve_pos(m, keep_natural, ofv, next_x, stock_gy)
                end
                next_x = next_x + 1
            end
            if F.stock_phantom_outvalve[name] then
                note_overlap(m, next_x, stock_gy, name .. "__so")
                occupy(m, next_x, stock_gy, name .. "__so")
                local L = m.layout[name] or {}
                L.so_gridx = next_x
                L.so_gridy = stock_gy
                m.layout[name] = L
            end
        end
    end

    -- Report overlapping fixed positions.
    local function describe(id)
        local base, kind = id:match("^(.-)__(%a+)$")
        local short = function(n)
            return n:sub(1, #p) == p and n:sub(#p + 1) or n
        end
        if kind == "sv" then return "the inflow valve of " .. short(base) end
        if kind == "so" then return "the outflow valve of " .. short(base) end
        if kind == "v" then return "the valve of " .. short(base) end
        if kind == "rv" then return "the return flow of " .. short(base) end
        return short(id)
    end
    for _, o in ipairs(m.overlaps) do
        local msg = string.format(
            "fixed positions overlap at (%s,%s): %s and %s.",
            tex_coord(o.x), tex_coord(o.y), describe(o.a), describe(o.b))
        if texio and texio.write_nl then
            texio.write_nl("Package numodel Warning: " .. msg)
        else
            io.stderr:write("[numodel] " .. msg .. "\n")
        end
    end

    -- Something left of column 0 (a fixed negative gridx, or the inflow
    -- valve of a fixed stock in column 0): move the diagram to the right,
    -- so that its columns start at 0.
    local left = 0
    local function see(x) if x and x < left then left = x end end
    for _, L in pairs(m.layout) do
        see(L.gridx)
        see(L.vpos_x); see(L.sv_gridx); see(L.so_gridx); see(L.rv_lo)
    end
    if left < 0 then
        -- whole columns, so that the automatic cells stay whole
        local dx = math.ceil(-left)
        for _, L in pairs(m.layout) do
            if L.gridx then
                L.gridx = L.gridx + dx
            end
            if L.vpos_x then L.vpos_x = L.vpos_x + dx end
            if L.sv_gridx then L.sv_gridx = L.sv_gridx + dx end
            if L.so_gridx then L.so_gridx = L.so_gridx + dx end
            if L.rv_lo then
                L.rv_lo, L.rv_hi = L.rv_lo + dx, L.rv_hi + dx
            end
        end
        local cells = {}
        for k, v in pairs(m.occupied) do
            local x, y = k:match("^(-?%d+),(-?%d+)$")
            cells[string.format("%d,%d", tonumber(x) + dx, tonumber(y))] = v
        end
        m.occupied = cells
    end

    -- Annotate roles on flow-classified vars (regardless of placement).
    for name, _ in var_iter(m) do
        local L = m.layout[name]; if not L then goto continue end
        if F.valve_for[name]      then L.role = "inflow-valve"
        elseif F.outvalve_for[name]  then L.role = "outflow-valve"
        elseif F.between_valve[name] then L.role = "between-valve"
        end
        ::continue::
    end
end

-- --- causals ---------------------------------------------------------
-- causal_bend: mirror \__numodel_check_obstacle.  Iterates occupied in
-- declaration order (we look up varlist members rather than the table
-- itself, so the result is deterministic regardless of hash order).
-- (x1,y1) -> (x2,y2) is the arrow; src and tgt are the variables at its
-- ends (nil for a valve without a variable).

local function causal_bend_xy(m, x1, y1, x2, y2, src, tgt)
    if not (x1 and y1 and x2 and y2) then return "none" end
    local lo_x, hi_x = math.min(x1,x2), math.max(x1,x2)
    local lo_y, hi_y = math.min(y1,y2), math.max(y1,y2)
    local function obstacle_bend(px, py)
        if (px == x1 and py == y1) or (px == x2 and py == y2) then
            return nil
        end
        if (px - x1) * (y2 - y1) == (py - y1) * (x2 - x1)
           and px >= lo_x and px <= hi_x
           and py >= lo_y and py <= hi_y
        then
            if 2 * py > y1 + y2 then return "right" else return "left" end
        end
        return nil
    end
    -- Walk all occupied cells in declaration order.
    for name, _ in var_iter(m) do
        local L = m.layout[name]
        if L and L.gridx and L.gridy and name ~= src and name ~= tgt then
            local b = obstacle_bend(L.gridx, L.gridy)
            if b then return b end
        end
    end
    -- The other cells that hold a valve: the valve of a variable that
    -- stays a node of its own (forrester, edu), and the unnamed valves
    -- beside a stock.  They aren't variables but do occupy a grid cell.
    for name, _ in var_iter(m) do
        local L = m.layout[name]
        if L then
            local b = L.vpos_x and obstacle_bend(L.vpos_x, L.vpos_y or 0)
            if b then return b end
            local U = m.layout[name .. "__ub"]
            b = U and U.gridx and obstacle_bend(U.gridx, U.gridy)
            if b then return b end
            if name ~= src and name ~= tgt then
                local y = L.sv_gridy or L.gridy
                b = L.sv_gridx and y and obstacle_bend(L.sv_gridx, y)
                if b then return b end
                y = L.so_gridy or L.gridy
                b = L.so_gridx and y and obstacle_bend(L.so_gridx, y)
                if b then return b end
            end
        end
    end
    return "none"
end

local function causal_bend(m, src, tgt)
    local L1 = m.layout[src]; local L2 = m.layout[tgt]
    if not (L1 and L2) then return "none" end
    return causal_bend_xy(m, L1.gridx, L1.gridy, L2.gridx, L2.gridy,
                          src, tgt)
end

function M.causals(p, diagram_style)
    diagram_style = diagram_style or "tight"
    local m = ensure_meta(p)
    local F = m.flows
    m.causals = {}
    -- Iterate deps in declaration order of the *target*.
    for tgt, _ in var_iter(m) do
        local deplist = m.deps[tgt]
        if deplist then
            local tmeta = m.meta[tgt]
            local tL    = m.layout[tgt]
            local tgt_ok = tmeta and tmeta.type ~= "system"
                       and tL and tL.gridx ~= nil
            if tgt_ok then
                for _, src in ipairs(deplist) do
                    local sm = m.meta[src]
                    local sL = m.layout[src]
                    local skip = false
                    if not sm or sm.type == "system" then skip = true end
                    if not skip and (not sL or sL.gridx == nil) then
                        skip = true
                    end
                    if not skip and F.inflow[tgt] == src then skip = true end
                    if not skip and F.outflow[tgt] == src then skip = true end
                    -- drawn to the unnamed valve by the emitter
                    for _, key in ipairs({ "stock_phantom_valve",
                                           "stock_phantom_outvalve" }) do
                        local list = F[key][tgt]
                        if not skip and list then
                            for x in list:gmatch("[^,]+") do
                                if x == src then skip = true end
                            end
                        end
                    end
                    for _, id in ipairs({ F.inflow[tgt] or "",
                                          F.outflow[tgt] or "" }) do
                        local list = F.unnamed_between[id]
                        if not skip and list then
                            for x in list:gmatch("[^,]+") do
                                if x == src then skip = true end
                            end
                        end
                    end
                    if not skip then
                        local bend = causal_bend(m, src, tgt)
                        local tgt_is_valve =
                            (F.valve_for[tgt] ~= nil)
                         or (F.outvalve_for[tgt] ~= nil)
                         or (F.between_valve[tgt] ~= nil)
                        -- In tight style a causal from a stock to its
                        -- own valve runs along the flow-arrow path; the
                        -- straight causal would be hidden by the flow.
                        -- Force a bend so it stays visible.  Only when
                        -- the stock and the valve sit on the *same*
                        -- row — when the gridmaxx wrap (or a manual
                        -- gridy) puts them on different rows the
                        -- causal goes vertical and never runs along
                        -- the flow pipe, so a straight arrow is fine.
                        -- Forrester and edu keep the aux node separate,
                        -- so the straight arrow there is fine too.
                        if bend == "none" and diagram_style == "tight"
                           and sm.type == "stock" and tgt_is_valve
                           and sL.gridy == tL.gridy
                           and (F.valve_for[tgt]      == src
                             or F.outvalve_for[tgt]   == src
                             or F.between_valve[tgt]  == src
                             or F.between_target[tgt] == src)
                        then
                            bend = "right"
                        end
                        m.causals[#m.causals + 1] = {
                            src = src, tgt = tgt,
                            bend = bend,
                            tgt_is_valve = tgt_is_valve,
                        }
                    end
                end
            end
        end
    end
    -- Arrows to a valve that is no variable of its own: from the
    -- variables of an unnamed valve, and in forrester/edu from a
    -- variable to its valve.  On one row they bend, or they would run
    -- along the flow pipe; otherwise they bend around what is in the way.
    local function to_valve(src, tgt, x2, y2)
        local L = m.layout[src]
        if not L or not L.gridx then
            return
        end
        local bend = "left"
        if L.gridy ~= y2 then
            bend = causal_bend_xy(m, L.gridx, L.gridy, x2, y2, src)
        end
        m.causals[#m.causals + 1] = {
            src = src, tgt = tgt, bend = bend, tgt_is_valve = true,
        }
    end
    for name, _ in var_iter(m) do
        local L = m.layout[name]
        if L and L.sv_gridx and F.stock_phantom_valve[name] then
            for x in F.stock_phantom_valve[name]:gmatch("[^,]+") do
                to_valve(x, name .. "__sv", L.sv_gridx, L.sv_gridy or L.gridy)
            end
        end
        if L and L.so_gridx and F.stock_phantom_outvalve[name] then
            for x in F.stock_phantom_outvalve[name]:gmatch("[^,]+") do
                to_valve(x, name .. "__so", L.so_gridx, L.so_gridy or L.gridy)
            end
        end
        local id = name .. "__ub"
        local U = m.layout[id]
        if U and U.gridx and F.unnamed_between[id] then
            for x in F.unnamed_between[id]:gmatch("[^,]+") do
                to_valve(x, id, U.gridx, U.gridy)
            end
        end
        if L and L.vpos_x then
            local bend = causal_bend_xy(m, L.gridx, L.gridy,
                                        L.vpos_x, L.vpos_y or 0, name)
            m.causals[#m.causals + 1] = {
                src = name, tgt = name .. "__v", bend = bend,
                tgt_is_valve = true,
            }
        end
    end
end

function M.compute_layout(p, diagram_style, max_gridx)
    M.build_deps(p)
    M.classify_flows(p)
    M.populate_occupied(p)
    M.auto_layout(p, diagram_style, max_gridx)
    M.causals(p, diagram_style)
end

-- --- dump_layout (snapshot serializer) -------------------------------

local function sorted_keys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys+1] = k end
    table.sort(keys)
    return keys
end

local function fmt_int(v)
    if v == nil then return "" end
    return tostring(v)
end

function M.dump_layout(p)
    local m = M.models[p]
    if not m then return "(no model)\n" end
    local out = {}
    out[#out+1] = "prefix=" .. p
    out[#out+1] = "vars:"
    for name, meta in var_iter(m) do
        local L = m.layout and m.layout[name] or {}
        out[#out+1] = string.format(
            "  %s: type=%s text=%s gridx=%s gridy=%s role=%s vpos_x=%s vpos_y=%s",
            name, meta.type, meta.text,
            fmt_int(L.gridx), fmt_int(L.gridy),
            L.role or "",
            fmt_int(L.vpos_x), fmt_int(L.vpos_y))
        if meta.decimals then
            out[#out] = out[#out] .. " decimals=" .. meta.decimals
        end
    end
    local F = m.flows or {}
    local function dump_map(label, t)
        out[#out+1] = label .. ":"
        for _, k in ipairs(sorted_keys(t or {})) do
            out[#out+1] = "  " .. k .. " -> " .. tostring(t[k])
        end
    end
    dump_map("flows.inflow",              F.inflow)
    dump_map("flows.outflow",             F.outflow)
    dump_map("flows.valve_for",           F.valve_for)
    dump_map("flows.outvalve_for",        F.outvalve_for)
    dump_map("flows.between_valve",       F.between_valve)
    dump_map("flows.between_target",      F.between_target)
    dump_map("flows.stock_valve",         F.stock_valve)
    dump_map("flows.stock_phantom_valve", F.stock_phantom_valve)
    dump_map("flows.stock_phantom_outvalve", F.stock_phantom_outvalve)
    if next(F.unnamed_between or {}) then
        dump_map("flows.unnamed_between", F.unnamed_between)
    end
    out[#out+1] = "flows.valve_extra_targets:"
    for _, k in ipairs(sorted_keys(F.valve_extra_targets or {})) do
        out[#out+1] = "  " .. k .. " -> " ..
            table.concat(F.valve_extra_targets[k], ",")
    end
    out[#out+1] = "flows.outvalve_extra_sources:"
    for _, k in ipairs(sorted_keys(F.outvalve_extra_sources or {})) do
        out[#out+1] = "  " .. k .. " -> " ..
            table.concat(F.outvalve_extra_sources[k], ",")
    end
    out[#out+1] = "deps:"
    for _, k in ipairs(sorted_keys(m.deps or {})) do
        out[#out+1] = "  " .. k .. " -> " .. table.concat(m.deps[k], ",")
    end
    out[#out+1] = "causals:"
    for _, c in ipairs(m.causals or {}) do
        out[#out+1] = string.format(
            "  %s -> %s bend=%s tgt_is_valve=%s",
            c.src, c.tgt, c.bend, tostring(c.tgt_is_valve))
    end
    if m.overlaps and #m.overlaps > 0 then
        out[#out+1] = "overlaps:"
        for _, o in ipairs(m.overlaps) do
            out[#out+1] = string.format("  %s,%s %s %s",
                tex_coord(o.x), tex_coord(o.y), o.a, o.b)
        end
    end
    out[#out+1] = ""
    return table.concat(out, "\n")
end

-- ====================================================================
-- Model export API
-- ====================================================================
-- The supported way for other packages (e.g. numodel-coach) to read a
-- model.  Returns a fresh copy, so callers may modify it freely:
--
--   {
--     prefix = "ball",
--     vars = {                         -- declaration order
--       { name = "ballV", short = "V", text = "v", type = "stock",
--         value = 0, value_expr = "0", unit = "\\m \\per \\s ",
--         sigfigs = 3, has_start = true,
--         decimals = 2,                    -- \mvar[decimals]; nil without
--         axis_min = 0, axis_max = 100,    -- axis range, or nil
--         axis_source = "diagram" },       -- "diagram": as drawn by
--                                          -- \diagrammodel; "computed":
--                                          -- nice_range of the series
--       ...
--     },
--     program = {                      -- rows in \textmodel order
--       { kind = "calc",    target = "ballV", expr = "\\ballV + ..." },
--       { kind = "ternary", target = ..., expr = "c ? a : b",
--         starred = false },
--       { kind = "text",    text = "..." },     -- \mruletext
--       { kind = "stop",    expr = "\\ballY <= 2" },
--     },
--     stop = "\\ballY <= 2",          -- nil without \mstop
--     maxiter = 20000,                 -- \numodelsetup{maxiter}; also
--                                      -- the exported iteration count
--     method = "euler",                -- or "rk4"
--   }
--
-- Expressions and units are the detokenized user input: variables
-- appear as their full macro names (\ballV), units as siunitx macros.
-- Translating them is up to the exporter.  Returns nil for an unknown
-- prefix.

local function copy_row(r)
    local c = {}
    for k, v in pairs(r) do c[k] = v end
    return c
end

function M.get_model(p)
    local m = M.models[p]
    if not m then return nil end
    local out = { prefix = p, vars = {}, program = {}, stop = m.stop,
        maxiter = M.model_setting(p, "maxiter"),
        angles  = M.model_setting(p, "angles"),
        engine  = M.model_setting(p, "engine"),
        method  = M.model_setting(p, "method"),
        instruction = M.instructions[p] }
    local seen = {}
    for name, meta in var_iter(m) do
        -- \mvar on an existing name registers it a second time; the
        -- export lists every variable once, at its first position.
        if meta and not seen[name] then
            seen[name] = true
            -- Axis range: as drawn by \diagrammodel, else what a
            -- diagram of the computed series would get.
            local amin, amax, asrc
            if m.axis and m.axis[name] then
                amin, amax, asrc = m.axis[name].min, m.axis[name].max, "diagram"
            else
                local data = m.steps and m.steps[name]
                if data and #data > 0 then
                    local lo, hi = math.huge, -math.huge
                    for _, x in ipairs(data) do
                        if x < lo then lo = x end
                        if x > hi then hi = x end
                    end
                    amin, amax = M.nice_range(lo, hi)
                    if amin then asrc = "computed" end
                end
            end
            out.vars[#out.vars + 1] = {
                name       = name,
                short      = name:sub(1, #p) == p and name:sub(#p + 1) or name,
                text       = meta.text,
                type       = meta.type,
                value      = meta.value,
                value_expr = meta.value_expr,
                unit       = meta.unit,
                sigfigs    = meta.sigfigs,
                decimals   = meta.decimals,
                has_start  = meta.value ~= nil,
                blank      = meta.blank,
                axis_min   = amin,
                axis_max   = amax,
                axis_source = asrc,
            }
        end
    end
    for i, r in ipairs(m.program or {}) do
        out.program[i] = copy_row(r)
    end
    return out
end

-- Human-readable dump of get_model(p), for tests and debugging.
function M.dump_model(p)
    local g = M.get_model(p)
    if not g then return "(no model)\n" end
    local out = { "prefix=" .. p, "vars:" }
    for _, v in ipairs(g.vars) do
        out[#out+1] = string.format(
            "  %s: short=%s type=%s text=%s value=%s value_expr=%s"
            .. " unit=%s sigfigs=%s",
            v.name, v.short, v.type, v.text, tostring(v.value),
            tostring(v.value_expr), tostring(v.unit), tostring(v.sigfigs))
        if v.decimals then
            out[#out] = out[#out] .. " decimals=" .. v.decimals
        end
        if v.blank then out[#out] = out[#out] .. " blank" end
        if v.axis_min then
            out[#out] = out[#out] .. string.format(" axis=[%s,%s](%s)",
                tostring(v.axis_min), tostring(v.axis_max), v.axis_source)
        end
    end
    out[#out+1] = "program:"
    for _, r in ipairs(g.program) do
        if r.kind == "text" then
            out[#out+1] = "  text: " .. r.text
        elseif r.kind == "stop" then
            out[#out+1] = "  stop" .. (r.blank and "[blank]" or "") .. ": "
                .. r.expr
        else
            out[#out+1] = string.format("  %s%s%s: %s := %s", r.kind,
                r.starred and "*" or "", r.blank and "[blank]" or "",
                r.target, r.expr)
        end
    end
    out[#out+1] = "stop=" .. tostring(g.stop)
    out[#out+1] = "maxiter=" .. tostring(g.maxiter)
    out[#out+1] = "angles=" .. tostring(g.angles)
    out[#out+1] = "engine=" .. tostring(g.engine)
    if g.method ~= "euler" then out[#out+1] = "method=" .. g.method end
    out[#out+1] = ""
    return table.concat(out, "\n")
end

-- ====================================================================
-- Model file export (\exportmodel)
-- ====================================================================
-- One model as a file of numodel commands, the format of the section
-- "Model files" in the manual.  The TeX side walks the declaration log
-- of the model (the model as it is after \copymodel, replace, before=
-- and \mremoverule) and hands every declaration over, detokenized;
-- this side formats and writes the file.  Deterministic: the same
-- model gives the same bytes.

M.export_format_version = 1

-- detokenize writes a space after every control word.  Before an
-- operator that is the space one types (\ballV + \ballA * \ballDt comes
-- back as typed); before another control sequence, a brace, bracket or
-- parenthesis, ^, _ or a comma it is dropped (\m\per\s, \text{?},
-- (\ballDt)), and at the end.  Idempotent: reading the result back and
-- detokenizing it gives the same string.
local tidy_drop = { ["\\"] = true, ["{"] = true, ["}"] = true,
    ["["] = true, ["]"] = true, ["("] = true, [")"] = true, ["^"] = true,
    ["_"] = true, [","] = true, [""] = true }
function M.export_tidy(s)
    s = s or ""
    local out, i, n = {}, 1, #s
    while i <= n do
        local c = s:sub(i, i)
        if c == "\\" and s:sub(i + 1, i + 1):match("%a") then
            local j = i + 1
            while j <= n and s:sub(j, j):match("%a") do j = j + 1 end
            out[#out + 1] = s:sub(i, j - 1)
            if s:sub(j, j) == " " and tidy_drop[s:sub(j + 1, j + 1)] then
                j = j + 1
            end
            i = j
        else
            out[#out + 1] = c
            i = i + 1
        end
    end
    return (table.concat(out):gsub("^%s+", ""):gsub("%s+$", ""))
end

local X = nil      -- the export being collected

function M.export_begin(p)
    X = { p = p, vars = {}, program = {}, warnings = {}, units = {},
          units_seen = {} }
end

local function export_warn(msg)
    X.warnings[#X.warnings + 1] = msg
end

-- A unit of the document's own (\DeclareSIUnit) used by the model: a
-- line \mprovideunit{\name}{symbol}, in the order of first use.
function M.export_unit(name)
    if X.units_seen[name] then return end
    X.units_seen[name] = true
    local sym, simple = M.unit_symbol(name)
    if not sym then
        export_warn("the unit \\" .. name .. " has no symbol numodel can read;"
            .. " it is not written")
        return
    end
    if not simple then
        export_warn("the unit \\" .. name .. " is a compound unit; written"
            .. " as the symbol " .. sym)
    end
    X.units[#X.units + 1] = { name = name, sym = sym }
end

-- An expression as the model computes with it: as typed, unless it uses
-- TeX macros that are no variable of this model (a \edef value,
-- \fpeval{...}); then their values, from the expanded form, with a
-- warning naming the macros.
local function export_expr(raw, expanded, what)
    local m = M.models[X.p] or { varlist = {} }
    local vars = {}
    for _, n in ipairs(m.varlist) do vars[n] = true end
    local other, seen = {}, {}
    for cs in raw:gmatch("\\(%a+)") do
        if not vars[cs] and not seen[cs] then
            seen[cs] = true
            other[#other + 1] = "\\" .. cs
        end
    end
    if #other == 0 then return M.export_tidy(raw) end
    export_warn(what .. " uses " .. table.concat(other, ", ")
        .. ", not a variable of the model; written as its value")
    return M.export_tidy(expanded)
end

-- k: a table of the parsed keys (strings; "" = not given).
function M.export_mvar(name, k, text, start_raw, start_exp, unit, sig, typ)
    -- decimals as \mvar reads it; an invalid value (already an error
    -- in the document) is not written.
    local d = (k.decimals or ""):match("^%s*(%d+)%s*$")
    k.decimals = d and tostring(math.tointeger(tonumber(d))) or ""
    X.vars[#X.vars + 1] = {
        name = name, k = k, text = M.export_tidy(text),
        start = export_expr(start_raw, start_exp,
            "the start value of " .. name),
        unit = M.export_tidy(unit), sig = M.export_tidy(sig),
        type = M.export_tidy(typ),
    }
end

function M.export_rule(target, star, k, expr_raw, expr_exp)
    X.program[#X.program + 1] = { kind = "rule", target = target,
        star = star, k = k,
        expr = export_expr(expr_raw, expr_exp, "the rule for " .. target) }
end

function M.export_text(k, text)
    X.program[#X.program + 1] = { kind = "text", text = M.export_tidy(text) }
end

function M.export_stop(star, k, expr_raw, expr_exp)
    X.program[#X.program + 1] = { kind = "stop", star = star, k = k,
        expr = export_expr(expr_raw, expr_exp, "the stop condition") }
end

-- Options in a fixed order; only those that differ from the default.
local function keylist(k, order)
    local out = {}
    for _, key in ipairs(order) do
        local v = k[key]
        if key == "blank" then
            if v == "true" then out[#out + 1] = "blank" end
        elseif v and v ~= "" then
            local tv = M.export_tidy(v)
            if key == "gridx" or key == "gridy" or key == "start-format"
               or key == "flowarrow-cloud-tip" or key == "decimals" then
                out[#out + 1] = key .. "=" .. tv
            else
                out[#out + 1] = key .. "={" .. tv .. "}"
            end
        end
    end
    if #out == 0 then return "" end
    return "[" .. table.concat(out, ", ") .. "]"
end

-- Write the collected model to path.  positions = "auto" | "fixed";
-- style and gridmaxx: the diagram the document draws, for "fixed".
-- Returns the warnings.
function M.export_write(path, version, positions, style, gridmaxx)
    local p = X.p
    if positions == "fixed" then
        M.compute_layout(p, style, gridmaxx)
        local m = M.models[p]
        for _, v in ipairs(X.vars) do
            local L = m.layout and m.layout[p .. v.name]
            local meta = m.meta[p .. v.name]
            if L and meta and meta.type ~= "system" and L.gridx then
                v.k.gridx = tex_coord(L.gridx)
                v.k.gridy = tex_coord(L.gridy)
            end
        end
    end
    local cw = M.computed_with[p] or {}
    local L = {}
    L[#L + 1] = string.format("%% numodel-model %d (numodel v%s)",
        M.export_format_version, version)
    L[#L + 1] = string.format(
        "\\newmodelprefix[angles=%s, engine=%s, maxiter=%d%s]{%s}",
        M.model_setting(p, "angles"),
        cw.engine or M.model_setting(p, "engine"),
        cw.maxiter or M.model_setting(p, "maxiter"),
        M.model_setting(p, "method") == "rk4" and ", method=rk4" or "", p)
    for _, u in ipairs(X.units) do
        L[#L + 1] = "\\mprovideunit{\\" .. u.name .. "}{" .. u.sym .. "}"
    end
    local vorder = { "gridx", "gridy", "alias", "aliasleft", "aliasright",
        "flowarrow-cloud-tip", "start-format", "decimals", "blank" }
    for _, v in ipairs(X.vars) do
        L[#L + 1] = string.format("\\mvar%s{%s}{%s}{%s}{%s}{%s}{%s}",
            keylist(v.k, vorder), v.name, v.text, v.start, v.unit, v.sig,
            v.type)
    end
    for _, r in ipairs(X.program) do
        if r.kind == "rule" then
            L[#L + 1] = string.format("\\mrule%s%s{%s}{%s}",
                r.star and "*" or "",
                keylist(r.k, { "blank", "alias", "aliasleft", "aliasright" }),
                r.target, r.expr)
        elseif r.kind == "text" then
            L[#L + 1] = "\\mruletext{" .. r.text .. "}"
        else
            L[#L + 1] = string.format("\\mstop%s%s{%s}",
                r.star and "*" or "", keylist(r.k, { "blank", "alias" }),
                r.expr)
        end
    end
    local ins = M.instructions[p]
    if ins then
        L[#L + 1] = "\\begin{modelinstruction}"
        local paras = {}
        for para in (M.export_tidy(ins) .. "\\par"):gmatch("(.-)\\par%f[%A]") do
            para = para:gsub("^%s+", ""):gsub("%s+$", "")
            if para ~= "" then paras[#paras + 1] = para end
        end
        L[#L + 1] = table.concat(paras, "\n\n")
        L[#L + 1] = "\\end{modelinstruction}"
    end
    local dir = path:match("^(.*)/[^/]*$")
    if dir and dir ~= "" and lfs and not lfs.isdir(dir) then
        local acc = ""
        for part in dir:gmatch("[^/]+") do
            acc = (acc == "" and part) or (acc .. "/" .. part)
            if not lfs.isdir(acc) then lfs.mkdir(acc) end
        end
    end
    local fh, err = io.open(path, "wb")
    if not fh then
        export_warn("cannot write " .. path .. ": " .. tostring(err))
    else
        fh:write(table.concat(L, "\n") .. "\n")
        fh:close()
    end
    local W = X.warnings
    X = nil
    return W
end

-- Called by \exportmodel: write, then report the warnings to TeX.
function M.tex_export_write(path, version, positions, style, gridmaxx)
    local p = X.p
    -- \ver@numodel.sty: "<date> v<version> <description>"
    version = version:match("v(%d[%w%.%-]*)") or version
    local W = M.export_write(path, version, positions, style,
        tonumber(gridmaxx) or 0)
    for _, w in ipairs(W) do
        tex.sprint("\\numodelexportwarn{")
        tex.sprint(-2, p)
        tex.sprint("}{")
        tex.sprint(-2, w)
        tex.sprint("}")
    end
    tex.sprint("\\numodelexportwritten{")
    tex.sprint(-2, path)
    tex.sprint("}")
end

-- ====================================================================
-- Plain-text rendering (Coachtaal and the English syllabus notation)
-- ====================================================================
-- Turns a model from get_model into plain text that can be typed into
-- modelling software: model rules and initial values, without math
-- mode.  Used by exporters such as numodel-coach; usable on its own
-- for a .txt per model (write_plaintext).
--
--   numodel.plain_name(text)           TeX display name -> plain name
--   numodel.plain_unit(unit)           siunitx input    -> "m/s^2"
--   numodel.plain_expr(expr, names, D) l3fp expression  -> plain text
--   numodel.plaintext(p, opts)         { body, init, names, warnings }
--   numodel.write_plaintext(p, path, opts)
--
-- opts.dialect is "NL" (Coachtaal, the default) or "EN".  The keyword
-- tables below mirror numodel-NL.def / numodel-EN.def; keep them in
-- sync.  They are separate because an export follows the target
-- software, not the syntax the document typesets.

M.dialects = {
    NL = {
        ["if"] = "Als", ["then"] = "Dan", ["else"] = "Anders",
        endif = "EindAls", ["and"] = "EN", ["or"] = "OF",
        ["not"] = "NIET", stop = "Stop",
        sign = "Teken", abs = "Abs", sqrt = "Sqrt", exp = "Exp",
        ln = "Ln", sin = "Sin", cos = "Cos", tan = "Tan",
        asin = "Arcsin", acos = "Arccos", atan = "Arctan",
        min = "Min", max = "Max", floor = "Entier", round = "Round",
        fact = "Fac", log10 = "Log", pi = "Pi",
        decimal = ",", argsep = ";", comment = "'",
        th_model = "Modelregels", th_initvals = "Startwaarden",
    },
    EN = {
        ["if"] = "IF", ["then"] = "THEN", ["else"] = "ELSE",
        endif = "ENDIF", ["and"] = "AND", ["or"] = "OR",
        ["not"] = "NOT", stop = "STOP",
        sign = "SIGN", abs = "ABS", sqrt = "SQRT", exp = "EXP",
        ln = "LN", sin = "SIN", cos = "COS", tan = "TAN",
        asin = "ARCSIN", acos = "ARCCOS", atan = "ARCTAN",
        min = "MIN", max = "MAX", floor = "INT", round = "ROUND",
        fact = "FACT", log10 = "LOG10", pi = "PI",
        decimal = ".", argsep = ",", comment = "'",
        th_model = "Model rules", th_initvals = "Initial values",
    },
}

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
-- Length in characters (UTF-8), for aligning comments after Δt or [ω].
local function ulen(s) return utf8.len(s) or #s end

-- --- names ------------------------------------------------------------

local greek = {
    alpha = "α", beta = "β", gamma = "γ", delta = "δ",
    epsilon = "ε", varepsilon = "ε", zeta = "ζ", eta = "η",
    theta = "θ", vartheta = "θ", iota = "ι", kappa = "κ",
    lambda = "λ", mu = "μ", nu = "ν", xi = "ξ", pi = "π",
    rho = "ρ", varrho = "ρ", sigma = "σ", tau = "τ",
    upsilon = "υ", phi = "φ", varphi = "φ", chi = "χ", psi = "ψ",
    omega = "ω",
    Gamma = "Γ", Delta = "Δ", Theta = "Θ", Lambda = "Λ", Xi = "Ξ",
    Pi = "Π", Sigma = "Σ", Upsilon = "Υ", Phi = "Φ", Psi = "Ψ",
    Omega = "Ω",
}
-- Public: also used by numodel-coach for instruction texts.
M.greek = greek

-- Wrappers whose argument is kept as-is: \text{res} -> res.
local name_wrappers = {
    text = true, mathrm = true, mathit = true, mathbf = true,
    mathsf = true, mathtt = true, textrm = true, textit = true,
    textbf = true, textnormal = true, operatorname = true,
    boldsymbol = true, mathnormal = true,
}
-- Spacing commands: dropped.
local name_spacing = { [","] = true, [";"] = true, [":"] = true,
    ["!"] = true, [" "] = true, quad = true, qquad = true }

-- CoachTaal reserved words (Coach 7 handleiding, "Gereserveerde
-- woorden"); compared case-insensitively.  A variable with such a name
-- is put in brackets.
local reserved = {}
for w in ([[Aan Abs Afgeleide AfgeleideGlad Als Anders ArcCos ArcSin
    ArcTan Bezier Bit Cos Dan Delta DeltaFil Doe Domein DrukAf
    EenheidStap EindAls EindDoe EindFunctie EindProcedure En Entier Exp
    Fac Filter Functie Geluid Herhaal Histogram Index Integraal Kolom Ln
    Log LoopTijd Max Min Niet Niveau Of Pi Procedure Puls PulsHerhaald
    Rand Repeteer ResetTellers Round Sin SlaOp Som Spline Sqr Sqrt Stop
    Stopwatch Tan Teken Tel Teller TotDat TotHier TussenTijd
    TweedeAfgeleide TweedeAfgeleideGlad Uit Wacht WasBitHoog WasBitLaag
    WisData Wordt ZetAan ZetAanAbsoluut ZetNiveau ZetUit ZetUitAbsoluut
    Zodra Zolang]]):gmatch("%a+") do
    reserved[w:lower()] = true
end

-- A name Coach accepts without brackets: letters (ASCII and Greek,
-- including Coach's own ∆ U+2206 and µ), digits and _, not starting
-- with a digit.  Tested in Coach 7: ΔT and λ work bare; a name in
-- brackets is marked red in the variable list.
local function bare_name(s)
    local first = true
    for _, c in utf8.codes(s) do
        local ok = (c >= 65 and c <= 90) or (c >= 97 and c <= 122)
            or c == 95 or (not first and c >= 48 and c <= 57)
            or (c >= 0x391 and c <= 0x3C9) or c == 0x2206 or c == 0xB5
        if not ok then return false end
        first = false
    end
    return not first
end

-- TeX display name -> plain name, e.g. F_{\text{res}} -> F_res,
-- \Delta t -> Δt, \lambda -> λ.  Anything Coach does not accept bare
-- -- spaces, a slash, reserved words -- is put in brackets, as Coach
-- itself does: [t_1/2], [Max].
-- Returns the name and, for unknown control sequences, a warning.
function M.plain_name(text)
    local warn
    local s = (text or ""):gsub("\\(%a+)%s*", function(cs)
        if greek[cs] then return greek[cs] end
        if name_wrappers[cs] then return "" end
        if name_spacing[cs] then return "" end
        warn = "unknown control sequence \\" .. cs .. " in name '"
            .. text .. "'"
        return cs
    end)
    s = s:gsub("\\([^%a])", function(c)
        return name_spacing[c] and "" or c
    end)
    s = s:gsub("[{}%s$]", "")
    if s == "" then return "[]", "empty name for '" .. tostring(text) .. "'" end
    if bare_name(s) and not reserved[s:lower()] then
        return s, warn
    end
    return "[" .. s .. "]", warn
end

-- --- units ------------------------------------------------------------

local unit_symbols = {
    metre = "m", meter = "m", m = "m", second = "s", s = "s",
    gram = "g", g = "g", kilogram = "kg", kg = "kg",
    ampere = "A", A = "A", kelvin = "K", K = "K", mole = "mol",
    mol = "mol", candela = "cd", cd = "cd",
    newton = "N", N = "N", joule = "J", J = "J", watt = "W", W = "W",
    pascal = "Pa", Pa = "Pa", hertz = "Hz", Hz = "Hz",
    coulomb = "C", C = "C", volt = "V", V = "V", ohm = "Ohm",
    farad = "F", F = "F", tesla = "T", T = "T", weber = "Wb",
    Wb = "Wb", henry = "H", H = "H", siemens = "S", S = "S",
    becquerel = "Bq", Bq = "Bq", gray = "Gy", Gy = "Gy",
    sievert = "Sv", Sv = "Sv", lumen = "lm", lux = "lx",
    litre = "L", liter = "L", L = "L", l = "L",
    minute = "min", hour = "h", h = "h", day = "d",
    degreeCelsius = "°C", celsius = "°C", degree = "°",
    percent = "%", bar = "bar", electronvolt = "eV", eV = "eV",
    astronomicalunit = "au", au = "au", dalton = "Da", Da = "Da",
    tonne = "t", hectare = "ha", angstrom = "Å", bel = "B",
    decibel = "dB", dB = "dB", neper = "Np", radian = "rad",
    steradian = "sr", arcminute = "'", arcsecond = "''",
}
local unit_prefixes = {
    quecto = "q", ronto = "r", yocto = "y", zepto = "z", atto = "a",
    femto = "f", pico = "p", nano = "n", micro = "u", milli = "m",
    centi = "c", deci = "d", deca = "da", deka = "da", hecto = "h",
    kilo = "k", mega = "M", giga = "G", tera = "T", peta = "P",
    exa = "E", zetta = "Z", yotta = "Y", ronna = "R", quetta = "Q",
}
-- siunitx abbreviations with a prefix built in (\km, \mA, ...).
local unit_abbrev = {
    fg = "fg", pg = "pg", ng = "ng", ug = "ug", mg = "mg",
    pm = "pm", nm = "nm", um = "um", mm = "mm", cm = "cm",
    dm = "dm", km = "km", as = "as", fs = "fs", ps = "ps",
    ns = "ns", us = "us", ms = "ms", fmol = "fmol", pmol = "pmol",
    nmol = "nmol", umol = "umol", mmol = "mmol", kmol = "kmol",
    pA = "pA", nA = "nA", uA = "uA", mA = "mA", kA = "kA",
    ul = "uL", ml = "mL", hl = "hL", uL = "uL", mL = "mL",
    hL = "hL", mHz = "mHz", kHz = "kHz", MHz = "MHz", GHz = "GHz",
    mN = "mN", kN = "kN", MN = "MN", kPa = "kPa", MPa = "MPa",
    GPa = "GPa", mohm = "mOhm", kohm = "kOhm", Mohm = "MOhm",
    pV = "pV", nV = "nV", uV = "uV", mV = "mV", kV = "kV",
    nW = "nW", uW = "uW", mW = "mW", kW = "kW", MW = "MW",
    GW = "GW", uJ = "uJ", mJ = "mJ", kJ = "kJ", MJ = "MJ",
    GJ = "GJ", meV = "meV", keV = "keV", MeV = "MeV", GeV = "GeV",
    TeV = "TeV", kWh = "kWh", fF = "fF", pF = "pF", nF = "nF",
    uF = "uF", mF = "mF", nH = "nH", uH = "uH", mH = "mH",
    mT = "mT", uT = "uT", nT = "nT",
}

-- Units declared with siunitx's \DeclareSIUnit that numodel's tables
-- do not know: name -> list of { sym, e } factors, from siunitx's own
-- formatting (\siunitx_unit_format:nN), registered by \mvar.
M.siunitx_units = {}
function M.register_unit(name, formatted)
    if M.siunitx_units[name] then return end
    local factors = {}
    -- \TextOrMath {°}{...} -> °
    formatted = formatted:gsub("\\TextOrMath%s*{([^{}]*)}%s*{[^{}]*{[^{}]*}[^{}]*}", "%1")
    for sym, rest in formatted:gmatch("\\mathrm%s*{([^{}]*)}([^\\]*)") do
        local e = tonumber(rest:match("%^%s*{?%s*(%-?%d+)")) or 1
        factors[#factors + 1] = { sym = sym, e = e }
    end
    if #factors == 0 then
        local plain = formatted:gsub("\\%a+", ""):gsub("[{}%s]", "")
        if plain ~= "" then factors[1] = { sym = plain, e = 1 } end
    end
    if #factors > 0 then M.siunitx_units[name] = factors end
end

-- The symbol of a unit of the document's own, as \mprovideunit writes
-- it (animals; km/h for a compound unit), and whether the unit is one
-- symbol, so that the symbol is its whole definition.
function M.unit_symbol(name)
    local f = M.siunitx_units[name]
    if not f then return nil, false end
    return (M.plain_unit("\\" .. name)), (#f == 1 and f[1].e == 1)
end

-- \mprovideunit on a unit that exists: its symbol when that differs
-- from sym, else "".
function M.unit_conflict(name, sym)
    local have = M.unit_symbol(name)
    local want = (M.plain_unit(sym))
    if have and have ~= want then tex.sprint(-2, have) end
end

local function fmt_power(sym, e)
    if e == 1 then return sym end
    return sym .. "^" .. tostring(e)
end

-- siunitx unit input -> Coach-style plain unit: \m\per\s\squared ->
-- m/s^2, \kilo\gram\metre\per\second\squared -> kg*m/s^2,
-- \mole\per\litre\per\second -> mol/(L*s), \per\second -> 1/s.
-- Literal input (m/s, kg.m) is passed through without braces/spaces.
-- Returns the unit and, for unknown macros, a warning.
function M.plain_unit(unit)
    unit = unit or ""
    if not unit:find("\\") then
        local lit = unit:gsub("[{}%s~]", "")
        return lit, nil
    end
    local factors, warn = {}, nil
    local prefix, pre_power, per = "", nil, false
    local i, n = 1, #unit
    local function add(sym)
        local e = pre_power or 1
        factors[#factors + 1] = { sym = prefix .. sym, e = per and -e or e }
        prefix, pre_power, per = "", nil, false
    end
    local function last_power(k)
        local f = factors[#factors]
        if f then f.e = f.e * k end
    end
    local function read_group()
        local j = unit:find("%S", i)
        if not j or unit:sub(j, j) ~= "{" then return nil end
        local k = unit:find("}", j, true)
        if not k then return nil end
        i = k + 1
        return tonumber(trim(unit:sub(j + 1, k - 1)))
    end
    while i <= n do
        local c = unit:sub(i, i)
        if c == "\\" then
            local cs = unit:match("^%a+", i + 1) or ""
            i = i + 1 + #cs
            if cs == "per" then per = true
            elseif cs == "square" then pre_power = 2
            elseif cs == "cubic" then pre_power = 3
            elseif cs == "squared" then last_power(2)
            elseif cs == "cubed" then last_power(3)
            elseif cs == "tothe" then
                local k = read_group(); if k then last_power(k) end
            elseif cs == "raiseto" then pre_power = read_group()
            elseif unit_prefixes[cs] then prefix = unit_prefixes[cs]
            elseif unit_symbols[cs] then add(unit_symbols[cs])
            elseif unit_abbrev[cs] then add(unit_abbrev[cs])
            elseif M.siunitx_units[cs] then
                -- a unit of the document's own (\DeclareSIUnit)
                local sign = per and -1 or 1
                for _, f in ipairs(M.siunitx_units[cs]) do
                    factors[#factors + 1] = { sym = prefix .. f.sym,
                        e = sign * f.e * (pre_power or 1) }
                    prefix = ""
                end
                pre_power, per = nil, false
            elseif cs ~= "" then
                warn = "unknown unit macro \\" .. cs .. " in '"
                    .. trim(unit) .. "'"
                add(cs)
            end
        elseif c:match("[%a%%°]") then
            -- Literal symbol mixed with macros (\kilo m): take a run.
            local run = unit:match("^[%a%%°\128-\255]+", i)
            i = i + #run
            add(run)
        else
            i = i + 1
        end
    end
    local num, den = {}, {}
    for _, f in ipairs(factors) do
        if f.e > 0 then num[#num + 1] = fmt_power(f.sym, f.e)
        elseif f.e < 0 then den[#den + 1] = fmt_power(f.sym, -f.e) end
    end
    local s = #num > 0 and table.concat(num, "*") or (#den > 0 and "1" or "")
    if #den == 1 then s = s .. "/" .. den[1]
    elseif #den > 1 then s = s .. "/(" .. table.concat(den, "*") .. ")" end
    return s, warn
end

-- --- expressions ------------------------------------------------------
-- An l3fp expression is parsed into a tree with l3fp's precedence and
-- printed with CoachTaal's.  The two differ, which is why a token-level
-- rewrite is not enough (Coach 7 handleiding, "Expressies"):
--   * Coach gives unary minus and ^ the same priority and evaluates
--     left to right, so l3fp's -x^2 = -(x^2) and a^b^c = a^(b^c) need
--     explicit parentheses.
--   * Relational expressions combined with En/Of/Niet must be in
--     parentheses: (x > 1) En (x < 2).
--   * l3fp binds juxtaposition tighter than / (1/2pi = 1/(2pi)); Coach
--     needs an explicit, parenthesised product.  That holds for a number
--     or constant next to one (2pi).  Next to parentheses l3fp gives
--     juxtaposition the priority of * (1/2(a+b) = (1/2)*(a+b)), and so
--     it is for a model variable: \fp_eval gets it as its value in
--     parentheses (\__numodel_fp_wrap:N in numodel.dtx), so
--     1/2\m\v^2 = (1/2)*m*v^2 in both engines and in the export.
-- Parentheses the user wrote are kept; others are added only where
-- needed.

local two_char_ops = {
    ["<="] = true, [">="] = true, ["!="] = true, ["=="] = true,
    ["&&"] = true, ["||"] = true, ["**"] = true,
}

local function tokenize(expr)
    local toks, i, n = {}, 1, #expr
    while i <= n do
        local c = expr:sub(i, i)
        if c:match("%s") then
            i = i + 1
        elseif c == "\\" then
            local cs = expr:match("^%a+", i + 1)
            if cs then
                toks[#toks + 1] = { t = "var", s = cs }
                i = i + 1 + #cs
            else
                i = i + 2      -- control symbol (\, etc.): ignore
            end
        elseif expr:match("^%.?%d", i) then
            local num = expr:match("^%d*%.?%d*", i)
            local ex = expr:match("^[eE][+-]?%d+", i + #num)
            if ex then num = num .. ex end
            toks[#toks + 1] = { t = "num", s = num }
            i = i + #num
        elseif c:match("%a") then
            local id = expr:match("^%a+", i)
            toks[#toks + 1] = { t = "id", s = id }
            i = i + #id
        elseif two_char_ops[expr:sub(i, i + 1)] then
            local op = expr:sub(i, i + 1)
            toks[#toks + 1] = { t = "op", s = op == "**" and "^" or op }
            i = i + 2
        elseif c == "{" or c == "(" then
            toks[#toks + 1] = { t = "(", brace = c == "{" }; i = i + 1
        elseif c == "}" or c == ")" then
            toks[#toks + 1] = { t = ")" }; i = i + 1
        elseif c == "," then
            toks[#toks + 1] = { t = "," }; i = i + 1
        else
            toks[#toks + 1] = { t = "op", s = c }; i = i + 1
        end
    end
    return toks
end

-- l3fp binding powers (higher binds tighter).
local infix_bp = {
    ["?"] = 1, ["||"] = 2, ["&&"] = 3,
    ["<"] = 4, [">"] = 4, ["<="] = 4, [">="] = 4, ["="] = 4,
    ["=="] = 4, ["!="] = 4,
    ["+"] = 5, ["-"] = 5, ["*"] = 6, ["/"] = 6,
    imul = 7, ["^"] = 9,
}
local PREFIX_BP = 8      -- unary +, -, !

local function starts_operand(tk)
    return tk and (tk.t == "num" or tk.t == "var" or tk.t == "id"
        or tk.t == "(")
end

-- Pratt parser over the token list.  Nodes:
--   {k="num",s} {k="var",s} {k="id",s} {k="call",s,args}
--   {k="paren",e} {k="neg",e} {k="pos",e} {k="not",e}
--   {k="bin",op,a,b} {k="tern",c,a,b}
local function parse(toks, W)
    local pos = 1
    local function peek() return toks[pos] end
    local function take() pos = pos + 1; return toks[pos - 1] end
    local expr
    local function nud()
        local tk = take()
        if not tk then
            W[#W + 1] = "incomplete expression"
            return { k = "num", s = "0" }
        end
        if tk.t == "num" then return { k = "num", s = tk.s } end
        if tk.t == "var" then return { k = "var", s = tk.s } end
        if tk.t == "id" then
            local nx = peek()
            if nx and nx.t == "(" then
                take()
                local args = {}
                if peek() and peek().t ~= ")" then
                    args[1] = expr(0)
                    while peek() and peek().t == "," do
                        take(); args[#args + 1] = expr(0)
                    end
                end
                if peek() and peek().t == ")" then take() end
                return { k = "call", s = tk.s, args = args }
            end
            return { k = "id", s = tk.s }
        end
        if tk.t == "(" then
            local e = expr(0)
            if peek() and peek().t == ")" then take() end
            return { k = "paren", e = e, brace = tk.brace }
        end
        if tk.t == "op" and (tk.s == "-" or tk.s == "+" or tk.s == "!") then
            local e = expr(PREFIX_BP)
            return { k = tk.s == "-" and "neg" or tk.s == "+" and "pos"
                or "not", e = e }
        end
        W[#W + 1] = "unexpected '" .. (tk.s or tk.t) .. "' in expression"
        return nud()
    end
    expr = function(rbp)
        local left = nud()
        while true do
            local tk = peek()
            if not tk then break end
            local op, bp
            if tk.t == "op" and infix_bp[tk.s] then
                op, bp = tk.s, infix_bp[tk.s]
            elseif starts_operand(tk) then
                -- Tight only between bare numbers and names (2pi); a
                -- variable or a parenthesis on either side makes it an
                -- ordinary product.
                local prev = toks[pos - 1]
                if (prev.t == "num" or prev.t == "id")
                   and (tk.t == "num" or tk.t == "id") then
                    op, bp = "imul", infix_bp.imul
                else
                    op, bp = "jmul", infix_bp["*"]
                end
            else
                break        -- ")", ",", ":" or junk: let the caller see it
            end
            if bp <= rbp then break end
            if op ~= "imul" and op ~= "jmul" then take() end
            local juxt = op == "jmul" or op == "imul"
            if op == "jmul" then op = "*" end
            if op == "?" then
                local a = expr(0)
                if peek() and peek().t == "op" and peek().s == ":" then take() end
                local b = expr(bp - 1)          -- right associative
                left = { k = "tern", c = left, a = a, b = b }
            elseif op == "^" then
                left = { k = "bin", op = "^", a = left, b = expr(bp - 1) }
            else
                left = { k = "bin", op = op, a = left, b = expr(bp),
                    juxt = juxt or nil }
            end
        end
        return left
    end
    local tree = expr(0)
    if pos <= #toks then
        W[#W + 1] = "trailing input ignored in expression"
    end
    return tree
end

local function fmt_number(s, D)
    if s:sub(1, 1) == "." then s = "0" .. s end
    s = s:gsub("[eE]", "E")
    if D.decimal ~= "." then s = s:gsub("%.", D.decimal) end
    return s
end

local relational = { ["<"] = true, [">"] = true, ["<="] = true,
    [">="] = true, ["="] = true, ["=="] = true, ["!="] = true }

-- CoachTaal printing strength (higher binds tighter).
local function strength(n)
    if n.k == "bin" then
        local op = n.op
        if op == "^" then return 60 end
        if op == "*" or op == "/" or op == "imul" then return 50 end
        if op == "+" or op == "-" then return 40 end
        if relational[op] then return 30 end
        if op == "&&" then return 20 end
        if op == "||" then return 10 end
    elseif n.k == "neg" or n.k == "pos" then return 60
    elseif n.k == "not" then return 25
    elseif n.k == "tern" then return 0 end
    return 100      -- num, var, id, call, paren
end

local print_node

local function paren(s) return "(" .. s .. ")" end

-- Function call -> plain text.  Rewrites that produce an operator
-- expression come back parenthesised, so they stay correct in any
-- context (x/cot(y) -> x/(1/Tan(y))).
local function print_call(n, ctx)
    local D, W = ctx.D, ctx.W
    local args = {}
    for i, a in ipairs(n.args) do args[i] = print_node(a, ctx) end
    local a1 = args[1] or ""
    -- Argument as a factor: parenthesised unless atomic.
    local f1 = n.args[1] and strength(n.args[1]) >= 100 and a1 or paren(a1)
    local function call(f, s) return f .. "(" .. s .. ")" end
    -- Angles (\numodelsetup{angles=...}): the unit in which the target
    -- program's Sin/Cos/Tan take their argument.  fwd_deg / fwd_rad:
    -- the argument of a degree (sind) / radian (sin) function, as that
    -- program's Sin needs it.  The inverse functions answer in the same
    -- unit (tested in Coach 7: with degrees Arctan(1) = 45, although
    -- the guide says "radialen"); inv_deg / inv_rad wrap them for an
    -- answer in degrees (asind) / radians (asin).
    local degrees = (M.active_angles or M.settings.angles) == "degrees"
    local fwd_deg = degrees and a1 or (D.pi .. "/180*" .. f1)
    local fwd_rad = degrees and ("180/" .. D.pi .. "*" .. f1) or a1
    local function inv_deg(f, s)
        if degrees then return call(f, s) end
        return paren("180/" .. D.pi .. "*" .. call(f, s))
    end
    local function inv_rad(f, s)
        if degrees then return paren(D.pi .. "/180*" .. call(f, s)) end
        return call(f, s)
    end
    local direct = {
        sign = D.sign, abs = D.abs, sqrt = D.sqrt, exp = D.exp,
        ln = D.ln, floor = D.floor, min = D.min, max = D.max,
    }
    local forward = { sin = D.sin, cos = D.cos, tan = D.tan }
    local name = n.s
    if direct[name] then
        return call(direct[name], table.concat(args, D.argsep))
    elseif forward[name] then
        return call(forward[name], fwd_rad)
    elseif name == "asin" then return inv_rad(D.asin, a1)
    elseif name == "acos" then return inv_rad(D.acos, a1)
    elseif name == "round" then
        if #args >= 2 then
            local p = "10^" .. (strength(n.args[2]) >= 100 and args[2]
                or paren(args[2]))
            return paren(call(D.round, f1 .. "*" .. p) .. "/" .. p)
        end
        return call(D.round, a1)
    elseif name == "fact" then
        return call(D.fact, a1)
    elseif name == "logb" then
        return call(D.floor, call(D.log10, call(D.abs, a1)))
    elseif name == "trunc" then
        return call(D.sign, a1) .. "*" .. call(D.floor, call(D.abs, a1))
    elseif name == "atan" then
        if #args == 2 then
            W[#W + 1] = "atan(y,x) exported as " .. D.atan
                .. "(y/x): the quadrant is lost"
            local y = strength(n.args[1]) >= 100 and args[1] or paren(args[1])
            local x = strength(n.args[2]) >= 100 and args[2] or paren(args[2])
            return inv_rad(D.atan, y .. "/" .. x)
        end
        return inv_rad(D.atan, a1)
    elseif name == "ceil" then
        return paren("-" .. call(D.floor, "-" .. f1))
    elseif name == "cot" then return paren("1/" .. call(D.tan, fwd_rad))
    elseif name == "csc" then return paren("1/" .. call(D.sin, fwd_rad))
    elseif name == "sec" then return paren("1/" .. call(D.cos, fwd_rad))
    elseif name == "acot" then return inv_rad(D.atan, "1/" .. f1)
    elseif name == "acsc" then return inv_rad(D.asin, "1/" .. f1)
    elseif name == "asec" then return inv_rad(D.acos, "1/" .. f1)
    elseif name == "sind" then return call(D.sin, fwd_deg)
    elseif name == "cosd" then return call(D.cos, fwd_deg)
    elseif name == "tand" then return call(D.tan, fwd_deg)
    elseif name == "cotd" then return paren("1/" .. call(D.tan, fwd_deg))
    elseif name == "cscd" then return paren("1/" .. call(D.sin, fwd_deg))
    elseif name == "secd" then return paren("1/" .. call(D.cos, fwd_deg))
    elseif name == "asind" then return inv_deg(D.asin, a1)
    elseif name == "acosd" then return inv_deg(D.acos, a1)
    elseif name == "atand" then return inv_deg(D.atan, a1)
    elseif name == "acotd" then return inv_deg(D.atan, "1/" .. f1)
    elseif name == "acscd" then return inv_deg(D.asin, "1/" .. f1)
    elseif name == "asecd" then return inv_deg(D.acos, "1/" .. f1)
    end
    W[#W + 1] = "function " .. name .. "() has no plain-text equivalent;"
        .. " exported unchanged"
    return call(name, table.concat(args, D.argsep))
end

print_node = function(n, ctx)
    local D, W = ctx.D, ctx.W
    local k = n.k
    if k == "num" then return fmt_number(n.s, D)
    elseif k == "var" then
        local nm = ctx.names[n.s]
        if not nm then
            W[#W + 1] = "unknown variable \\" .. n.s
            nm = n.s
        end
        return nm
    elseif k == "id" then
        local s = n.s
        if s == "pi" then return D.pi
        elseif s == "deg" then return paren(D.pi .. "/180")
        elseif s == "true" then return "1"
        elseif s == "false" then return "0" end
        W[#W + 1] = "unknown identifier '" .. s .. "'"
        return s
    elseif k == "call" then return print_call(n, ctx)
    elseif k == "paren" then return paren(print_node(n.e, ctx))
    elseif k == "neg" or k == "pos" then
        -- Coach: -x^2 = (-x)^2, so a power operand needs parentheses.
        local e = n.e
        local s = print_node(e, ctx)
        if strength(e) < 100 then s = paren(s) end
        return (k == "neg" and "-" or "+") .. s
    elseif k == "not" then
        -- Niet x, Niet(x > 1)
        local s = print_node(n.e, ctx)
        if n.e.k == "paren" then return D["not"] .. s end
        if strength(n.e) < 100 then return D["not"] .. paren(s) end
        return D["not"] .. " " .. s
    elseif k == "tern" then
        W[#W + 1] = "nested conditional (?:) cannot be exported"
        return paren(print_node(n.c, ctx) .. " ? " .. print_node(n.a, ctx)
            .. " : " .. print_node(n.b, ctx))
    end
    -- Binary operator.
    local op, a, b = n.op, n.a, n.b
    local s = strength(n)
    local sa, sb = print_node(a, ctx), print_node(b, ctx)
    local la, lb = strength(a), strength(b)
    local wrap_a, wrap_b
    if op == "&&" or op == "||" then
        -- Relational operands of En/Of must be parenthesised.
        wrap_a = (a.k == "bin" and relational[a.op]) or la < s
        wrap_b = (b.k == "bin" and relational[b.op]) or lb < s
    elseif op == "^" then
        -- Coach evaluates ^ left to right, at the priority of unary
        -- minus: both operands must be atomic, except that a negated
        -- atom may stand in the exponent (A^-B).
        wrap_a = la <= 60
        wrap_b = lb < 60 or (b.k == "bin" and b.op == "^")
            or ((b.k == "neg" or b.k == "pos") and strength(b.e) < 100)
    elseif relational[op] then
        wrap_a = la <= s
        wrap_b = lb <= s
    else
        wrap_a = la < s
        -- Left to right: a-(b+c), a/(b*c) and a/(2pi) keep their group.
        wrap_b = lb < s or (lb == s and (op == "-" or op == "/"
            or op == "imul"))
    end
    if wrap_a then sa = paren(sa) end
    if wrap_b then sb = paren(sb) end
    local sym
    if op == "&&" then sym = " " .. D["and"] .. " "
    elseif op == "||" then sym = " " .. D["or"] .. " "
    elseif op == "==" then sym = " = "
    elseif op == "!=" then sym = " <> "
    elseif relational[op] or op == "+" or op == "-" then
        sym = " " .. op .. " "
    elseif op == "imul" then sym = "*"
    else sym = op end
    return sa .. sym .. sb
end

-- l3fp expression -> plain text in dialect D (a table from M.dialects
-- or a dialect name).  names maps control-word names (without the
-- backslash) to plain names.  Returns the text and a list of warnings.
function M.plain_expr(expr, names, D)
    if type(D) ~= "table" then D = M.dialects[D or "NL"] end
    local W = {}
    local tree = parse(tokenize(expr or ""), W)
    return print_node(tree, { D = D, W = W, names = names or {} }), W
end

-- Split a top-level conditional "c ? a : b" (as in \mrule).  Returns
-- the printed condition and branches, or nil when expr is not one.
local function plain_ternary(expr, names, D, W)
    local tree = parse(tokenize(expr or ""), W)
    if tree.k ~= "tern" then return nil end
    local ctx = { D = D, W = W, names = names }
    return print_node(tree.c, ctx), print_node(tree.a, ctx),
        print_node(tree.b, ctx)
end

-- --- graphical export helpers (numodel-coach, mode=graphic) ---------

-- Variables (control-word names) an expression refers to, as a set.
local function collect_refs(n, out)
    if type(n) ~= "table" then return out end
    if n.k == "var" then out[n.s] = true end
    for _, key in ipairs({ "a", "b", "c", "e" }) do
        if n[key] then collect_refs(n[key], out) end
    end
    if n.args then
        for _, x in ipairs(n.args) do collect_refs(x, out) end
    end
    return out
end
function M.expr_refs(expr)
    return collect_refs(parse(tokenize(expr or ""), {}), {})
end

-- Split "c ? a : b" into its printed parts (nil when expr is not a
-- conditional).
function M.plain_ternary(expr, names, D)
    if type(D) ~= "table" then D = M.dialects[D or "NL"] end
    local W = {}
    local c, a, b = plain_ternary(expr, names or {}, D, W)
    return c, a, b, W
end

-- Remove one factor dt from a product: a*dt -> a, dt*a -> a,
-- a*dt/m -> a/m, dt -> 1.  nil when the node is no such product.
local function remove_dt(n, dt)
    if n.k == "var" and n.s == dt then return { k = "num", s = "1" } end
    if n.k == "paren" then
        local e = remove_dt(n.e, dt)
        return e and { k = "paren", e = e, brace = n.brace }
    end
    if n.k == "bin" and (n.op == "*" or n.op == "imul") then
        local a = remove_dt(n.a, dt)
        if a then
            if a.k == "num" and a.s == "1" then return n.b end
            return { k = "bin", op = n.op, a = a, b = n.b, juxt = n.juxt }
        end
        local b = remove_dt(n.b, dt)
        if b then
            if b.k == "num" and b.s == "1" then return n.a end
            return { k = "bin", op = n.op, a = n.a, b = b, juxt = n.juxt }
        end
    elseif n.k == "bin" and n.op == "/" then
        local a = remove_dt(n.a, dt)
        if a then return { k = "bin", op = "/", a = a, b = n.b } end
    end
    return nil
end

-- A stock rule "X := X + a*dt - b*dt ..." split into its rates: a list
-- of { sign = 1 | -1, node = <rate> }, or nil, the reason, a code for
-- it and the term concerned.  target and dt: control-word names.
local function flow_terms(tree, target, dt)
    local terms = {}
    local function split(n, sign)
        if n.k == "bin" and (n.op == "+" or n.op == "-") then
            split(n.a, sign)
            split(n.b, n.op == "-" and -sign or sign)
        elseif n.k == "paren" and n.e.k == "bin"
               and (n.e.op == "+" or n.e.op == "-") then
            split(n.e, sign)
        elseif n.k == "neg" then split(n.e, -sign)
        elseif n.k == "pos" then split(n.e, sign)
        else terms[#terms + 1] = { node = n, sign = sign } end
    end
    split(tree, 1)
    local self, out = 0, {}
    for _, t in ipairs(terms) do
        if t.node.k == "var" and t.node.s == target then
            if t.sign ~= 1 then
                return nil, "the stock occurs with a minus sign", "self", t.node
            end
            self = self + 1
        else
            local r = remove_dt(t.node, dt)
            if not r then
                return nil, "a term without a factor dt",
                    collect_refs(t.node, {})[target] and "self"
                    or collect_refs(t.node, {})[dt] and "dt" or "nodt", t.node
            end
            if collect_refs(r, {})[dt] then
                return nil, "a term with dt more than once", "dt", t.node
            end
            -- -a*dt parses as (-a)*dt: the minus belongs to the sign.
            local sign = t.sign
            while r.k == "neg" or r.k == "paren" do
                if r.k == "neg" then sign = -sign end
                r = r.e
            end
            out[#out + 1] = { sign = sign, node = r }
        end
    end
    if self ~= 1 then
        return nil, "the stock does not occur once on the right", "self", tree
    end
    return out
end

-- The same as printed flows: a list of { sign, expr = <printed rate>,
-- refs = <set> }, or nil and the reason.
function M.plain_flow_terms(expr, target, dt, names, D)
    if type(D) ~= "table" then D = M.dialects[D or "NL"] end
    local W = {}
    local terms, why = flow_terms(parse(tokenize(expr or ""), W), target, dt)
    if not terms then return nil, why end
    if #terms == 0 then return nil, "no flow" end
    local ctx = { D = D, W = W, names = names or {} }
    local out = {}
    for i, t in ipairs(terms) do
        out[i] = { sign = t.sign, expr = print_node(t.node, ctx),
            refs = collect_refs(t.node, {}) }
    end
    return out, W
end

-- ====================================================================
-- Lua engine (\computemodel[engine=lua])
-- ====================================================================
-- Compiles the l3fp rule expressions -- parsed with the same parser as
-- the plain-text rendering above -- into Lua functions and runs the
-- model loop in Lua: some hundreds of times faster than \fp_eval.
--
-- l3fp computes in decimal, Lua in binary doubles.  Values agree to
-- about 15 significant digits, but a comparison on a boundary can tip:
-- 10 steps of 0.1 give 0.99999999999999989, so "t >= 1" would hold one
-- step late.  Comparisons therefore use a relative tolerance of 1e-9,
-- which reproduces l3fp's decisions (checked on 800 combinations of
-- time step and stop time).
--
-- Expressions must use model variables, numbers, operators and l3fp
-- functions only; TeX macros other than model variables are expanded
-- by the TeX side before compilation.  Whatever cannot be compiled
-- makes compile_model return nil and a reason; \computemodel then
-- falls back to \fp_eval for that model.

local EPS = 1e-9
local function tol(a, b)
    return EPS * math.max(1, math.abs(a), math.abs(b))
end
-- Runtime helpers available to compiled code (as upvalue H).
local H = {}
function H.lt(a, b) return (a < b - tol(a, b)) and 1 or 0 end
function H.le(a, b) return (a <= b + tol(a, b)) and 1 or 0 end
function H.gt(a, b) return (a > b + tol(a, b)) and 1 or 0 end
function H.ge(a, b) return (a >= b - tol(a, b)) and 1 or 0 end
function H.eq(a, b) return (math.abs(a - b) <= tol(a, b)) and 1 or 0 end
function H.ne(a, b) return (math.abs(a - b) > tol(a, b)) and 1 or 0 end
-- l3fp's && and || return an operand, like Lua's and/or with 0 as false.
function H.and_(a, b) if a == 0 then return a end return b end
function H.or_(a, b) if a ~= 0 then return a end return b end
function H.not_(a) return (a == 0) and 1 or 0 end
function H.tern(c, a, b) if c ~= 0 then return a end return b end
function H.sign(x) return (x > 0 and 1.0) or (x < 0 and -1.0) or 0.0 end
-- l3fp rounds ties to even.
local function round_even(x)
    local f = math.floor(x)
    local d = x - f
    if d > 0.5 then return f + 1 end
    if d < 0.5 then return f end
    return (f % 2 == 0) and f or f + 1
end
function H.round(x, n)
    n = n or 0
    local s = 10^n
    return round_even(x * s) / s
end
function H.trunc(x, n)
    n = n or 0
    local s = 10^n
    local y = x * s
    return (y >= 0 and math.floor(y) or math.ceil(y)) / s
end
function H.ceil(x, n)
    n = n or 0
    local s = 10^n
    return math.ceil(x * s) / s
end
function H.floor(x, n)
    n = n or 0
    local s = 10^n
    return math.floor(x * s) / s
end
-- fact: as l3fp, for whole numbers >= 0 only (else NaN).
function H.fact(x)
    if x ~= x or x < 0 or x ~= math.floor(x) then return 0/0 end
    local r = 1.0                 -- a float: 21! does not fit an integer
    for i = 2, x do
        r = r * i
        if r == math.huge then break end
    end
    return r
end
-- logb: the decimal exponent, as l3fp (16 significant digits):
-- logb(1234) = 3, logb(0.05) = -2.
function H.logb(x)
    if x == 0 then return -math.huge end
    if x ~= x or x == math.huge or x == -math.huge then
        return math.abs(x)
    end
    return tonumber(string.format("%.15e", x):match("e([-+]%d+)$")) + 0.0
end
function H.min(...) return math.min(...) end
function H.max(...) return math.max(...) end
function H.atan(y, x)
    if x == nil then return math.atan(y) end
    return math.atan(y, x)
end
local DEG = math.pi / 180
local lua_fn = {
    sqrt = "math.sqrt", exp = "math.exp", ln = "math.log", abs = "math.abs",
    sin = "math.sin", cos = "math.cos", tan = "math.tan",
    asin = "math.asin", acos = "math.acos",
    sign = "H.sign", round = "H.round", trunc = "H.trunc",
    ceil = "H.ceil", floor = "H.floor", min = "H.min", max = "H.max",
    atan = "H.atan", fact = "H.fact", logb = "H.logb",
}
-- Functions defined through others: name -> Lua template ($1 = arg).
local lua_fn_tpl = {
    cot = "(1/math.tan($1))", csc = "(1/math.sin($1))",
    sec = "(1/math.cos($1))",
    acot = "math.atan(1/($1))", acsc = "math.asin(1/($1))",
    asec = "math.acos(1/($1))",
    sind = "math.sin(DEG*($1))", cosd = "math.cos(DEG*($1))",
    tand = "math.tan(DEG*($1))",
    cotd = "(1/math.tan(DEG*($1)))", cscd = "(1/math.sin(DEG*($1)))",
    secd = "(1/math.cos(DEG*($1)))",
    asind = "(math.asin($1)/DEG)", acosd = "(math.acos($1)/DEG)",
    atand = "(math.atan($1)/DEG)",
    acotd = "(math.atan(1/($1))/DEG)", acscd = "(math.asin(1/($1))/DEG)",
    asecd = "(math.acos(1/($1))/DEG)",
}
local lua_const = { pi = "math.pi", deg = "DEG", ["true"] = "1.0",
    ["false"] = "0.0", inf = "math.huge", nan = "(0/0)" }
local lua_binop = { ["+"] = "+", ["-"] = "-", ["*"] = "*", ["/"] = "/",
    imul = "*", ["^"] = "^" }
local lua_cmp = { ["<"] = "H.lt", ["<="] = "H.le", [">"] = "H.gt",
    [">="] = "H.ge", ["="] = "H.eq", ["=="] = "H.eq", ["!="] = "H.ne",
    ["&&"] = "H.and_", ["||"] = "H.or_" }

-- AST (from parse) -> Lua expression source.  vars: set of control-word
-- names that are model variables.  Raises an error string for anything
-- it cannot translate.
local function to_lua(n, vars)
    local k = n.k
    if k == "num" then
        -- Always a float: Lua 5.3 reads 2 as an integer, and integer
        -- products wrap around without a warning (N := N*2 is 0 after
        -- 64 steps).  l3fp, and so engine=fpeval, has no integers.
        local s = n.s
        if s:sub(1, 1) == "." then s = "0" .. s end
        if not s:find("[.eE]") then s = s .. ".0" end
        return "(" .. s .. ")"
    elseif k == "var" then
        if not vars[n.s] then error("\\" .. n.s .. " is not a variable of this model", 0) end
        return "v[\"" .. n.s .. "\"]"
    elseif k == "id" then
        local c = lua_const[n.s]
        if not c then error("unknown name '" .. n.s .. "'", 0) end
        return c
    elseif k == "paren" then return "(" .. to_lua(n.e, vars) .. ")"
    elseif k == "neg" then return "(-" .. to_lua(n.e, vars) .. ")"
    elseif k == "pos" then return to_lua(n.e, vars)
    elseif k == "not" then return "H.not_(" .. to_lua(n.e, vars) .. ")"
    elseif k == "tern" then
        return "H.tern(" .. to_lua(n.c, vars) .. "," .. to_lua(n.a, vars)
            .. "," .. to_lua(n.b, vars) .. ")"
    elseif k == "call" then
        local args = {}
        for i, a in ipairs(n.args) do args[i] = to_lua(a, vars) end
        if lua_fn[n.s] then
            return lua_fn[n.s] .. "(" .. table.concat(args, ",") .. ")"
        elseif lua_fn_tpl[n.s] and #args == 1 then
            return (lua_fn_tpl[n.s]:gsub("%$1", function() return args[1] end))
        end
        error("unknown function '" .. n.s .. "'", 0)
    elseif k == "bin" then
        local a, b = to_lua(n.a, vars), to_lua(n.b, vars)
        if lua_binop[n.op] then
            return "(" .. a .. lua_binop[n.op] .. b .. ")"
        elseif lua_cmp[n.op] then
            return lua_cmp[n.op] .. "(" .. a .. "," .. b .. ")"
        end
        error("unknown operator '" .. n.op .. "'", 0)
    end
    error("cannot translate expression", 0)
end

local function compile_expr(expr, vars)
    local W = {}
    local tree = parse(tokenize(expr or ""), W)
    if #W > 0 then error(W[1], 0) end
    local src = "local v = ...; return " .. to_lua(tree, vars)
    local f, err = load(src, "=numodel rule", "t", { H = H, math = math, DEG = DEG })
    if not f then error(err, 0) end
    return f
end

-- Compile model p: rules = { {target, expr}, ... } in execution order,
-- stop = the stop expression.  Expressions are the TeX side's expanded,
-- detokenized form (model variables as \<fullname>).  Returns the
-- compiled model or nil and a reason.
function M.compile_model(p, rules, stop)
    local m = M.models[p]
    if not m then return nil, "unknown model" end
    local vars = {}
    for _, name in ipairs(m.varlist) do vars[name] = true end
    local ok, res = pcall(function()
        local c = { rules = {}, stop = compile_expr(stop, vars) }
        for i, r in ipairs(rules) do
            if not vars[r[1]] then error("rule for unknown variable " .. r[1], 0) end
            c.rules[i] = { r[1], compile_expr(r[2], vars) }
        end
        return c
    end)
    if not ok then return nil, res end
    return res
end

-- Run compiled model c for p from the start values init (name ->
-- number), exactly like \computemodel's loop: record every variable,
-- count the step, stop when the condition holds, else run the rules in
-- order; give up after maxiter steps.  Unless dry, the series are
-- stored as \computemodel's are.  Returns steps, final values, and
-- whether maxiter was hit.
function M.run_compiled(p, c, init, maxiter, dry)
    local m = M.models[p]
    local names = {}
    local seen = {}
    for _, n in ipairs(m.varlist) do
        if not seen[n] then seen[n] = true; names[#names + 1] = n end
    end
    local v = {}
    -- Start values as floats (see to_lua): tonumber("1") is an integer.
    for _, n in ipairs(names) do v[n] = (tonumber(init[n]) or 0) + 0.0 end
    local series = {}
    for _, n in ipairs(names) do series[n] = {} end
    local steps, hit = 0, false
    local rules, stop = c.rules, c.stop
    while true do
        for _, n in ipairs(names) do
            local s = series[n]; s[#s + 1] = v[n]
        end
        steps = steps + 1
        if stop(v) == 1 then break end      -- as \computemodel: exactly 1
        for i = 1, #rules do
            local r = rules[i]
            v[r[1]] = r[2](v)
        end
        if steps > maxiter then hit = true; break end
    end
    if not dry then
        m.steps = series
        m.nsteps = steps
        m.same_step = nil
    end
    return steps, v, hit
end

-- ====================================================================
-- Runge-Kutta of the fourth order (\newmodelprefix[method=rk4])
-- ====================================================================
-- The rules stay difference equations as typed, X := X + rate*dt.  For
-- RK4 they are read as the differential equations dX/dt = rate behind
-- them, and that system is solved with the classical method, as Coach
-- 7 does in its graphical and equation modes:
--
--   k1 = f(t, y)               k2 = f(t + h/2, y + h/2*k1)
--   k3 = f(t + h/2, y + h/2*k2)   k4 = f(t + h, y + h*k3)
--   y := y + h*(k1 + 2*k2 + 2*k3 + k4)/6
--
-- Consequences, all described in the manual:
--   * all stocks change at the same time: the order of the rules does
--     not matter; auxiliaries are computed in the order of their
--     dependencies, from the stocks of the same moment;
--   * a recorded step holds the stocks and the auxiliaries that belong
--     to them (m.same_step), also in step 0;
--   * only a model that is a system of differential equations will do.
--     rk4_analyse says in plain words why another one is not.

-- Tree -> l3fp source (variables as \name), for the rates in
-- \textmodel.  Parentheses are those of the tree.
local function unparse(n)
    local k = n.k
    if k == "num" or k == "id" then return n.s
    elseif k == "var" then return "\\" .. n.s .. " "
    elseif k == "paren" then
        if n.brace then return "{" .. unparse(n.e) .. "}" end
        return "(" .. unparse(n.e) .. ")"
    elseif k == "neg" then return "-" .. unparse(n.e)
    elseif k == "pos" then return "+" .. unparse(n.e)
    elseif k == "not" then return "!" .. unparse(n.e)
    elseif k == "tern" then
        return unparse(n.c) .. " ? " .. unparse(n.a) .. " : " .. unparse(n.b)
    elseif k == "call" then
        local args = {}
        for i, a in ipairs(n.args) do args[i] = unparse(a) end
        return n.s .. "(" .. table.concat(args, ", ") .. ")"
    end
    local a, b = unparse(n.a), unparse(n.b)
    if n.juxt then return a .. " " .. b end
    if n.op == "^" or n.op == "/" then return a .. n.op .. b end
    return a:gsub("%s+$", "") .. " " .. n.op .. " " .. b
end
local function source(n)
    return trim((unparse(n):gsub(" +([%)}%^/,])", "%1"):gsub("  +", " ")))
end

-- The rates of flow_terms as one tree: a - b + c.
local function join_terms(terms)
    if #terms == 0 then return { k = "num", s = "0" } end
    local tree
    for i, t in ipairs(terms) do
        local e = t.node
        -- a sum or conditional as one of several terms, or negated
        if strength(e) <= 40 and (#terms > 1 or t.sign < 0) then
            e = { k = "paren", e = e }
        end
        if i == 1 then
            tree = t.sign < 0 and { k = "neg", e = e } or e
        else
            tree = { k = "bin", op = t.sign < 0 and "-" or "+", a = tree, b = e }
        end
    end
    return tree
end

-- Analyse the rules { {target, expr}, ... } of model p.  Returns
--   { time, dt, stocks = { {name, rate} }, aux = { {name, tree} } },
-- the auxiliaries in the order of their dependencies, a list of
-- problems (empty: suitable) and a list of notes (warnings).
function M.rk4_analyse(p, rules)
    local m = M.models[p]
    local problems, notes = {}, {}
    local function short(n)
        return n:sub(1, #p) == p and #n > #p and n:sub(#p + 1) or n
    end
    -- Expressions in messages: short names, no backslashes.
    local function text(n)
        return (source(n):gsub("\\(%a+)", short))
    end
    local function problem(s) problems[#problems + 1] = s end
    local tree, order, known, refs = {}, {}, {}, {}
    for _, n in ipairs(m.varlist) do known[n] = true end
    for _, r in ipairs(rules) do
        local W = {}
        local n, t = r[1], parse(tokenize(r[2] or ""), W)
        while t.k == "paren" do t = t.e end
        if #W > 0 then
            problem("rule for " .. short(n) .. ": " .. W[1])
        elseif not known[n] then
            problem("rule for " .. short(n) .. ": there is no \\mvar for it")
        elseif tree[n] then
            problem("rule for " .. short(n) .. ": it has more than one rule."
                .. " With RK4 every variable has one equation; combine them")
        else
            tree[n], order[#order + 1] = t, n
            refs[n] = collect_refs(t, {})
        end
    end

    -- The time, t := t + dt, a variable of type system.
    local time, dt, almost
    for _, n in ipairs(order) do
        if not time and refs[n][n] and m.meta and m.meta[n]
           and m.meta[n].type == "system" then
            local others = {}
            for x in pairs(refs[n]) do
                if x ~= n and known[x] then others[#others + 1] = x end
            end
            local t = #others == 1 and flow_terms(tree[n], n, others[1])
            if t and #t == 1 and t[1].sign == 1 and t[1].node.k == "num"
               and tonumber(t[1].node.s) == 1 then
                time, dt = n, others[1]
            end
            almost = almost or n
        end
    end
    if not time and almost then
        problem("rule for " .. short(almost) .. ": '" .. text(tree[almost])
            .. "' is not of the form " .. short(almost) .. " + dt, with dt a"
            .. " variable for the time step. RK4 needs that variable: declare"
            .. " it with \\mvar and use it in the rules of all stocks")
        return nil, problems, notes
    elseif not time then
        problem("there is no rule for the time of the form t + dt, with t a"
            .. " variable of type system and dt a variable for the time step")
        return nil, problems, notes
    end
    if tree[dt] then
        problem("rule for " .. short(dt) .. ": the time step must be constant")
    end
    local tn, dn = short(time), short(dt)

    -- Stocks (their rule refers to themselves) and auxiliaries.
    local stocks, is_stock, aux = {}, { [time] = true }, {}
    local jump = " This is a jump, not a rate of change"
    local function rate_of(n, t, branch)
        while t.k == "paren" do t = t.e end
        if t.k == "tern" then
            local a = rate_of(n, t.a, true)
            local b = a and rate_of(n, t.b, true)
            return b and { k = "tern", c = t.c, a = a, b = b }
        end
        local v = short(n)
        local terms, _, code, term = flow_terms(t, n, dt)
        -- A branch without the stock itself (a reset to 0): flow_terms may
        -- report a missing dt first, but the branch is a jump all the same.
        local used = collect_refs(t, {})
        if branch and not terms and not used[dt]
           and (code == "self" or not used[n]) then
            problem("rule for " .. v .. ": one branch sets " .. v .. " to '"
                .. text(t) .. "' at once." .. jump
                .. " (an event such as a bounce or a reset)")
            return nil
        end
        if terms then return join_terms(terms) end
        if code == "self" then
            problem("rule for " .. v .. ": '" .. text(t) .. "' is not of the"
                .. " form " .. v .. " + rate*" .. dn .. ". Write it as " .. v
                .. " plus or minus terms that each have the factor " .. dn)
        elseif code == "dt" then
            problem("rule for " .. v .. ": in the term '" .. text(term)
                .. "' the time step is not a single factor " .. dn
                .. ". Give the rate of change only; RK4 takes care of the"
                .. " change of the rate within a step")
        elseif term.k == "var" and refs[term.s] and refs[term.s][dt] then
            local d = short(term.s)
            problem("rule for " .. v .. ": " .. d .. " is the change during"
                .. " one step ('" .. text(tree[term.s]) .. "'). Leave out "
                .. d .. " and write the rate itself times " .. dn .. " in the"
                .. " rule for " .. v)
        else
            problem("rule for " .. v .. ": the term '" .. text(term)
                .. "' has no factor " .. dn .. ", so it is added in every step,"
                .. " however small the step is." .. jump)
        end
        return nil
    end
    local pos = {}
    for i, n in ipairs(order) do
        pos[n] = i
        if n == time or n == dt then
        elseif refs[n][n] then
            is_stock[n] = true
            local r = rate_of(n, tree[n])
            if r and collect_refs(r, {})[dt] then
                problem("rule for " .. short(n) .. ": the condition or rate"
                    .. " uses the time step " .. dn)
            elseif r then
                stocks[#stocks + 1] = { n, r }
            end
        else
            aux[#aux + 1] = n
        end
    end
    -- A step quantity in a stock rule is reported there, once.
    local blamed = table.concat(problems, "\n")
    for _, n in ipairs(aux) do
        if refs[n][dt] and not blamed:find(": " .. short(n)
               .. " is the change during", 1, true) then
            problem("rule for " .. short(n) .. ": it uses the time step " .. dn
                .. ". With RK4 only the rules of the stocks do; a change per"
                .. " step or a difference with the previous step does not exist")
        end
    end

    -- Auxiliaries in the order of their dependencies.
    local is_aux, state, sorted = {}, {}, {}
    for _, n in ipairs(aux) do is_aux[n] = true end
    local looped = false
    local function visit(n, path)
        if state[n] == 2 or looped then return end
        path[#path + 1] = n
        if state[n] == 1 then
            local names, on = {}, false
            for _, x in ipairs(path) do
                if x == n then on = true end
                if on then names[#names + 1] = short(x) end
            end
            problem("the rules for " .. table.concat(names, " -> ")
                .. " need each other's value. In a computation step by step"
                .. " that is the value of the previous step; with RK4 there"
                .. " is no such value")
            looped = true
            return
        end
        state[n] = 1
        local list = {}
        for x in pairs(refs[n]) do if is_aux[x] then list[#list + 1] = x end end
        table.sort(list, function(a, b) return pos[a] < pos[b] end)
        for _, x in ipairs(list) do visit(x, path) end
        path[#path] = nil
        state[n] = 2
        sorted[#sorted + 1] = { n, tree[n] }
    end
    for _, n in ipairs(aux) do visit(n, {}) end

    -- "V_old := V" before the rule of V, used after it: the step-by-step
    -- way to remember a value.  With RK4 it is simply equal to V.
    for _, n in ipairs(aux) do
        local t = tree[n]
        if t.k == "var" and is_stock[t.s] and pos[n] < pos[t.s] then
            for _, x in ipairs(order) do
                if pos[x] > pos[t.s] and refs[x][n] and refs[x][t.s] then
                    notes[#notes + 1] = short(n) .. " is always equal to "
                        .. short(t.s) .. " with RK4, also in the rule for "
                        .. short(x) .. "; it does not hold the value of the"
                        .. " previous step"
                    break
                end
            end
        end
    end
    if #stocks == 0 and #problems == 0 then
        notes[#notes + 1] = "there is no stock, so RK4 and Euler give the"
            .. " same results"
    end
    if #problems > 0 then return nil, problems, notes end
    return { time = time, dt = dt, stocks = stocks, aux = sorted },
        problems, notes
end

-- Analyse and compile.  Returns the compiled model, or nil; then the
-- problems and the notes.
function M.rk4_compile(p, rules, stop)
    if not M.models[p] then return nil, { "unknown model" }, {} end
    local A, problems, notes = M.rk4_analyse(p, rules)
    if not A then return nil, problems, notes end
    local vars = {}
    for _, name in ipairs(M.models[p].varlist) do vars[name] = true end
    local env = { H = H, math = math, DEG = DEG }
    local function compile(tree, what)
        local ok, src = pcall(to_lua, tree, vars)
        local f, err
        if ok then
            f, err = load("local v = ...; return " .. src, "=numodel rule",
                "t", env)
        else err = src end
        if not f then
            problems[#problems + 1] = what .. ": " .. tostring(err)
                .. " (RK4 is computed in Lua, which does not have it)"
        end
        return f
    end
    local function rule_name(n) return "rule for " .. n:sub(#p + 1) end
    local c = { time = A.time, dt = A.dt, stocks = {}, aux = {} }
    for i, r in ipairs(A.stocks) do
        c.stocks[i] = { r[1], compile(r[2], rule_name(r[1])) }
    end
    for i, r in ipairs(A.aux) do
        c.aux[i] = { r[1], compile(r[2], rule_name(r[1])) }
    end
    local W = {}
    local tree = parse(tokenize(stop or ""), W)
    if #W > 0 then problems[#problems + 1] = "stop condition: " .. W[1]
    else c.stop = compile(tree, "stop condition") end
    if #problems > 0 then return nil, problems, notes end
    return c, problems, notes
end

-- Run compiled RK4 model c from the start values init.  The loop is that
-- of run_compiled (record, count, stop condition, step, safety limit),
-- so \<prefix>steps, \mstep and the diagrams work alike.
function M.run_rk4(p, c, init, maxiter, dry)
    local m = M.models[p]
    local names, seen, v, series = {}, {}, {}, {}
    for _, n in ipairs(m.varlist) do
        if not seen[n] then
            seen[n] = true
            names[#names + 1] = n
            v[n] = (tonumber(init[n]) or 0) + 0.0
            series[n] = {}
        end
    end
    local stocks, aux, time, h = c.stocks, c.aux, c.time, v[c.dt]
    local ns, na = #stocks, #aux
    local function auxiliaries()
        for i = 1, na do v[aux[i][1]] = aux[i][2](v) end
    end
    local function rates()
        local k = {}
        for i = 1, ns do k[i] = stocks[i][2](v) end
        return k
    end
    local y = {}
    -- The state y + f*k at time t.
    local function state(t, f, k)
        v[time] = t
        for i = 1, ns do v[stocks[i][1]] = y[i] + f * k[i] end
        auxiliaries()
    end
    local steps, hit = 0, false
    auxiliaries()
    while true do
        for _, n in ipairs(names) do
            local s = series[n]; s[#s + 1] = v[n]
        end
        steps = steps + 1
        if c.stop(v) == 1 then break end
        if steps > maxiter then hit = true; break end
        local t = v[time]
        for i = 1, ns do y[i] = v[stocks[i][1]] end
        local k1 = rates()
        state(t + h / 2, h / 2, k1); local k2 = rates()
        state(t + h / 2, h / 2, k2); local k3 = rates()
        state(t + h, h, k3);         local k4 = rates()
        local k = {}
        for i = 1, ns do
            k[i] = (k1[i] + 2 * k2[i] + 2 * k3[i] + k4[i]) / 6
        end
        state(t + h, h, k)
    end
    if not dry then
        m.steps = series
        m.nsteps = steps
        m.same_step = true
    end
    return steps, v, hit
end

-- For \textmodel: the rates of model p as l3fp source, from the rules as
-- typed.  M.rk4_view = { time = <name>, [<stock>] = { all = <rate> } or
-- { all, ["true"] = , ["false"] = } for a conditional }; nil when the
-- model is not suitable, with the problems in M.rk4_problems -- unless
-- a rule contains macros that are no variable of the model: those are
-- only known expanded, and \computemodel judges them.
function M.rk4_prepare_view(p)
    M.rk4_view, M.rk4_problems = nil, {}
    local m = M.models[p]
    if not m then return end
    local rules, known, foreign = {}, {}, false
    for _, n in ipairs(m.varlist) do known[n] = true end
    for i, r in ipairs(m.rules or {}) do
        rules[i] = { r.target, r.expr }
        for cs in r.expr:gmatch("\\(%a+)") do
            if not known[cs] then foreign = true end
        end
    end
    local A, problems = M.rk4_analyse(p, rules)
    if not A then
        if not foreign then M.rk4_problems = problems end
        return
    end
    M.rk4_view = { time = A.time }
    for _, r in ipairs(A.stocks) do
        local t = r[2]
        local e = { all = source(t) }
        if t.k == "tern" and t.a.k ~= "tern" and t.b.k ~= "tern" then
            e["true"], e["false"] = source(t.a), source(t.b)
        end
        M.rk4_view[r[1]] = e
    end
end
function M.tex_rk4_rate(name, key)
    local e = M.rk4_view and M.rk4_view[name]
    if type(e) == "table" and e[key] then tex.sprint(-2, e[key]) end
end
function M.tex_rk4_count(what)
    tex.sprint(-2, tostring(#(M["rk4_" .. what] or {})))
end
-- Whether the problems of p are new (each error is given once).
function M.tex_rk4_new_problems(p)
    local all = table.concat(M.rk4_problems, "\n")
    local new = all ~= "" and M.rk4_reported[p] ~= all
    if new then M.rk4_reported[p] = all end
    tex.sprint(-2, new and "true" or "false")
end


-- A number as TeX gets it back: what \fp_eval would accept, rounded to
-- 12 significant digits so that binary noise (162.6000000000094 after
-- 8130 steps of 0.02, 0.30000000000000004) does not show when a value
-- is typeset directly.  Used for everything handed back to TeX: final
-- values, \mstep, \mstepat, min/max, coordinates and table cells.
function M.tex_number(x)
    if x ~= x then return "nan" end
    if x == math.huge then return "inf" end
    if x == -math.huge then return "-inf" end
    x = tonumber(string.format("%.12g", x))
    if x == math.floor(x) and math.abs(x) < 1e15 then
        return string.format("%d", x)
    end
    return (string.format("%.12g", x))
end

-- Called from \computemodel.  Compiles and runs the model; on success
-- stores the final values in M.engine_result for the TeX side.
-- Returns nothing; the TeX side reads M.engine_status ("ok" or the
-- reason for falling back).
M.engine_rules = {}
function M.engine_add_rule(target, expr)
    M.engine_rules[#M.engine_rules + 1] = { target, expr }
end
function M.engine_run(p, stop, maxiter, dry, method)
    if method == "rk4" then
        local c, problems, notes = M.rk4_compile(p, M.engine_rules, stop)
        M.engine_rules = {}
        M.rk4_problems, M.rk4_notes = problems or {}, notes or {}
        if not c then
            M.engine_status = "unsuitable"
            return
        end
        local steps, v, hit = M.run_rk4(p, c, M.engine_init or {},
            tonumber(maxiter), dry)
        M.engine_result = { steps = steps, values = v, hit = hit }
        M.engine_status = "ok"
        return
    end
    local c, why = M.compile_model(p, M.engine_rules, stop)
    M.engine_rules = {}
    if not c then
        M.engine_status = why
        return
    end
    local init = M.engine_init or {}
    local steps, v, hit = M.run_compiled(p, c, init, tonumber(maxiter), dry)
    M.engine_result = { steps = steps, values = v, hit = hit }
    M.engine_status = "ok"
end
-- engine=compare: after the \fp_eval run (whose series are stored),
-- compare with the Lua run kept in M.engine_result.  Returns a short
-- description of the differences, or "" when they agree.
function M.engine_compare(p)
    local r = M.engine_result
    local m = M.models[p]
    if not r or not m or not m.steps then return "" end
    local out = {}
    if r.steps ~= m.nsteps then
        out[#out + 1] = string.format("%d steps instead of %d", r.steps, m.nsteps)
    end
    for name, series in pairs(m.steps) do
        local a, b = series[#series], r.values[name]
        if a and b then
            local scale = 1
            for _, x in ipairs(series) do
                if math.abs(x) > scale then scale = math.abs(x) end
            end
            if math.abs(a - b) > 1e-8 * scale then
                out[#out + 1] = string.format("%s = %s instead of %s", name,
                    M.tex_number(b), M.tex_number(a))
            end
        end
    end
    table.sort(out)
    return table.concat(out, "; ")
end
M.engine_init = {}
function M.engine_set_init(name, value)
    M.engine_init[name] = tonumber(value)
end

-- Whole model -> { body = rules text, init = initial values text,
-- names = { fullname -> plain name }, warnings = { ... } }.
function M.plaintext(p, opts)
    opts = opts or {}
    -- The angles of this model, for the printer above (also for an
    -- exporter that prints expressions of the model after this call).
    M.active_angles = M.model_setting(p, "angles")
    local D = M.dialects[opts.dialect or "NL"]
    if not D then error("numodel: unknown dialect " .. tostring(opts.dialect)) end
    local g = M.get_model(p)
    if not g then return nil end
    -- blanks=open (pupil's version): [blank] rules, stop conditions and
    -- start values become comments "' lhs := ..."; filled: in full.
    local open = (opts.blanks or M.settings.blanks) ~= "filled"
    local W, names, used = {}, {}, {}
    local function note(w) if w then W[#W + 1] = w end end
    for _, v in ipairs(g.vars) do
        local nm, w = M.plain_name(v.text)
        note(w)
        if used[nm] then
            note("variables " .. used[nm] .. " and " .. v.name
                .. " both export as '" .. nm .. "'; using '" .. v.short
                .. "' for " .. v.name)
            nm = v.short
        end
        used[nm] = v.name
        names[v.name] = nm
    end
    local function expr(e)
        local s, ws = M.plain_expr(e, names, D)
        for _, w in ipairs(ws) do W[#W + 1] = w end
        return s
    end
    local body = {}
    for _, r in ipairs(g.program) do
        if open and r.blank and (r.kind == "calc" or r.kind == "ternary") then
            body[#body + 1] = D.comment .. " " .. names[r.target] .. " := ..."
        elseif open and r.blank and r.kind == "stop" then
            body[#body + 1] = D.comment .. " " .. D["if"] .. " ... "
                .. D["then"] .. " " .. D.stop .. " " .. D.endif
        elseif r.kind == "calc" then
            body[#body + 1] = names[r.target] .. " := " .. expr(r.expr)
        elseif r.kind == "ternary" then
            local c, a, b = plain_ternary(r.expr, names, D, W)
            local lhs = names[r.target]
            if not c then
                body[#body + 1] = lhs .. " := " .. expr(r.expr)
            elseif r.starred then
                body[#body + 1] = D["if"] .. " " .. c .. " " .. D["then"]
                body[#body + 1] = "  " .. lhs .. " := " .. a
                body[#body + 1] = D["else"]
                body[#body + 1] = "  " .. lhs .. " := " .. b
                body[#body + 1] = D.endif
            else
                body[#body + 1] = D["if"] .. " " .. c .. " " .. D["then"]
                    .. " " .. lhs .. " := " .. a .. " " .. D["else"]
                    .. " " .. lhs .. " := " .. b .. " " .. D.endif
            end
        elseif r.kind == "stop" then
            body[#body + 1] = D["if"] .. " " .. expr(r.expr) .. " "
                .. D["then"] .. " " .. D.stop .. " " .. D.endif
        elseif r.kind == "text" then
            -- Free TeX: keep its words as a comment.
            local t = r.text:gsub("\\%a+%s*", " "):gsub("[{}$\\]", "")
            t = trim(t:gsub("%s+", " "))
            note("free-text row exported as a comment: " .. t)
            body[#body + 1] = D.comment .. " " .. t
        end
    end
    -- Initial values: name := value, unit as an aligned comment.
    local rows, width = {}, 0
    for _, v in ipairs(g.vars) do
        if v.has_start and open and v.blank then
            rows[#rows + 1] = { D.comment .. " " .. names[v.name] .. " := ...", "" }
        elseif v.has_start then
            local lhs = names[v.name] .. " := " .. expr(v.value_expr)
            local u, w = M.plain_unit(v.unit)
            note(w)
            rows[#rows + 1] = { lhs, u }
            if ulen(lhs) > width then width = ulen(lhs) end
        end
    end
    local init = {}
    for _, r in ipairs(rows) do
        if r[2] ~= "" then
            init[#init + 1] = r[1] .. string.rep(" ", width - ulen(r[1]) + 2)
                .. D.comment .. r[2]
        else
            init[#init + 1] = r[1]
        end
    end
    return {
        body = table.concat(body, "\n") .. "\n",
        init = table.concat(init, "\n") .. "\n",
        names = names,
        warnings = W,
    }
end

-- Write model rules and initial values to one text file, each part
-- under a comment header.  Returns the plaintext table.
function M.write_plaintext(p, path, opts)
    local r = M.plaintext(p, opts)
    if not r then return nil end
    local D = M.dialects[(opts and opts.dialect) or "NL"]
    local f = assert(io.open(path, "w"))
    f:write(D.comment, " ", D.th_model, "\n", r.body, "\n",
            D.comment, " ", D.th_initvals, "\n", r.init)
    f:close()
    return r
end

-- --- thin TeX-side getters (called via \directlua) -------------------

local function meta_field(p, name, field)
    local m = M.models[p]; if not m or not m.meta then return "" end
    local meta = m.meta[name]; if not meta then return "" end
    return meta[field] or ""
end

local function layout_field(p, name, field)
    local m = M.models[p]; if not m or not m.layout then return "" end
    local L = m.layout[name]; if not L then return "" end
    return L[field]
end

function M.role_of(p, name)
    local r = layout_field(p, name, "role"); tex.sprint(r or "")
end
function M.gridx_of(p, name)
    local v = layout_field(p, name, "gridx")
    tex.sprint(v == nil and "-1" or tostring(v))
end
function M.gridy_of(p, name)
    local v = layout_field(p, name, "gridy")
    tex.sprint(v == nil and "-1" or tostring(v))
end
function M.vpos_x_of(p, name)
    local v = layout_field(p, name, "vpos_x")
    tex.sprint(v == nil and "" or tostring(v))
end
function M.vpos_y_of(p, name)
    local v = layout_field(p, name, "vpos_y")
    tex.sprint(v == nil and "" or tostring(v))
end

-- ====================================================================
-- TeX-side state writeback after compute_layout.
-- ====================================================================
-- Emits expl3 statements that fill the TeX-side cache the emitters
-- (place_node, flow-builders, emit_natural_and_phantom,
-- emit_stock_valve) still read.  After this call:
--   * \<name>gridx / \<name>gridy hold the auto-placed coordinates
--   * \l__numodel_valve_for_prop / outvalve_for_prop / between_valve_prop
--     / between_target_prop / stock_valve_prop are populated 1:1 from
--     numodel.models[p].flows
--   * \l__numodel_vpos_x_prop holds the phantom-valve gridx
--     (forrester / edu only); vpos_y is implicit (always 0)
--
-- Caller side (\__numodel_lua_layout_writeback:) clears the props
-- before invoking this so we always render from a clean slate.

function M.tex_writeback(p)
    local m = M.models[p]
    if not m then return end
    local lines = {}
    local function emit(s) lines[#lines+1] = s end

    -- 1. gridx / gridy per var.
    for _, name in ipairs(m.varlist) do
        local L = m.layout and m.layout[name] or {}
        -- empty = no position (automatic and not placed)
        local gx = L.gridx == nil and "" or tex_coord(L.gridx)
        local gy = L.gridy == nil and "" or tex_coord(L.gridy)
        emit(string.format(
            "\\cs_gset:cpe { %s gridx } { %s }", name, gx))
        emit(string.format(
            "\\cs_gset:cpe { %s gridy } { %s }", name, gy))
    end

    -- 2. vpos_x / vpos_y props (only when set — diagram-style=forrester|edu).
    for _, name in ipairs(m.varlist) do
        local L = m.layout and m.layout[name] or {}
        if L.vpos_x then
            emit(string.format(
                "\\prop_put:Nnn \\l__numodel_vpos_x_prop {%s} {%s}",
                name, tex_coord(L.vpos_x)))
        end
        if L.vpos_y then
            emit(string.format(
                "\\prop_put:Nnn \\l__numodel_vpos_y_prop {%s} {%s}",
                name, tex_coord(L.vpos_y)))
        end
    end

    -- 3. flow props — match the maps that classify_flows builds.
    local F = m.flows or {}
    local function dump_prop(propname, t)
        for k, v in pairs(t or {}) do
            emit(string.format(
                "\\prop_put:Nnn \\%s {%s} {%s}",
                propname, k, v))
        end
    end
    dump_prop("l__numodel_valve_for_prop",           F.valve_for)
    dump_prop("l__numodel_outvalve_for_prop",        F.outvalve_for)
    dump_prop("l__numodel_between_valve_prop",       F.between_valve)
    dump_prop("l__numodel_between_target_prop",      F.between_target)
    dump_prop("l__numodel_stock_valve_prop",         F.stock_valve)
    dump_prop("l__numodel_stock_phantom_valve_prop", F.stock_phantom_valve)
    dump_prop("l__numodel_return_flow_prop",         F.return_flow)
    -- A between-flow without a variable: value {source}{target}{x}{y}.
    for id, _ in pairs(F.unnamed_between or {}) do
        local L = m.layout and m.layout[id] or {}
        if L.gridx then
            emit(string.format(
                "\\prop_put:Nnn \\l__numodel_unnamed_between_prop {%s} {{%s}{%s}{%s}{%s}}",
                id, F.between_valve[id], F.between_target[id],
                tex_coord(L.gridx), tex_coord(L.gridy)))
        end
    end

    -- valve_extra_targets: one entry per shared inflow valve.  The
    -- prop value is a comma-list of secondary stock names; the
    -- renderer iterates it to draw a curved branch per extra target.
    for fv, list in pairs(F.valve_extra_targets or {}) do
        if #list > 0 then
            emit(string.format(
                "\\prop_put:Nnn \\l__numodel_valve_extras_prop {%s} {%s}",
                fv, table.concat(list, ",")))
        end
    end
    -- outvalve_extra_sources: mirror of valve_extra_targets for shared
    -- outflow valves.  Value = comma-list of extra source stocks
    -- (primary lives in outvalve_for[fv]).
    for fv, list in pairs(F.outvalve_extra_sources or {}) do
        if #list > 0 then
            emit(string.format(
                "\\prop_put:Nnn \\l__numodel_outvalve_extras_prop {%s} {%s}",
                fv, table.concat(list, ",")))
        end
    end

    -- stock_valve / stock_phantom_valve also store the virtual valve-slot
    -- coordinates as "<stock>__svgx" / "<stock>__svgy" -> N.  The y-slot
    -- is non-zero only when the auto layout had to wrap (gridmaxx),
    -- pushing the stock row up — without that the emitter's hardcoded
    -- y=0 would render the phantom valve at row 0 instead of next to
    -- the shifted stock.
    for stock, _ in pairs(F.stock_valve or {}) do
        local L = m.layout and m.layout[stock] or {}
        if L.sv_gridx then
            emit(string.format(
                "\\prop_put:Nnn \\l__numodel_stock_valve_prop {%s__svgx} {%s}",
                stock, tex_coord(L.sv_gridx)))
            emit(string.format(
                "\\prop_put:Nnn \\l__numodel_stock_valve_prop {%s__svgy} {%s}",
                stock, tex_coord(L.sv_gridy or L.gridy or 0)))
        end
    end
    for stock, _ in pairs(F.stock_phantom_valve or {}) do
        local L = m.layout and m.layout[stock] or {}
        if L.sv_gridx then
            emit(string.format(
                "\\prop_put:Nnn \\l__numodel_stock_phantom_valve_prop {%s__svgx} {%s}",
                stock, tex_coord(L.sv_gridx)))
            emit(string.format(
                "\\prop_put:Nnn \\l__numodel_stock_phantom_valve_prop {%s__svgy} {%s}",
                stock, tex_coord(L.sv_gridy or L.gridy or 0)))
        end
    end
    for stock, src in pairs(F.stock_phantom_outvalve or {}) do
        local L = m.layout and m.layout[stock] or {}
        if L.so_gridx then
            emit(string.format(
                "\\prop_put:Nnn \\l__numodel_stock_phantom_outvalve_prop {%s} {%s}",
                stock, src))
            emit(string.format(
                "\\prop_put:Nnn \\l__numodel_stock_phantom_outvalve_prop {%s__sogx} {%s}",
                stock, tex_coord(L.so_gridx)))
            emit(string.format(
                "\\prop_put:Nnn \\l__numodel_stock_phantom_outvalve_prop {%s__sogy} {%s}",
                stock, tex_coord(L.so_gridy or L.gridy or 0)))
        end
    end

    -- tex.print injects under the *caller*'s catcodes, so wrap with
    -- \ExplSyntaxOn/Off so `_`/`:` are letters when the cs-names get
    -- tokenized.  (Caller is user-document scope.)
    table.insert(lines, 1, "\\ExplSyntaxOn")
    lines[#lines+1] = "\\ExplSyntaxOff"
    tex.print(lines)
end

-- ====================================================================
-- A2 — Causal-arrow emitter.
-- ====================================================================
-- Emits one \draw line per causal in numodel.models[p].causals.
-- Causals targeting a valve are pushed to \l__numodel_late_causals_tl
-- (rendered after the white-filled valve overlay layer); the rest go
-- to \g__numodel_graphic_tl directly.  Mirrors the demux that the
-- expl3 \prop_map_inline:Nn \g_numodel_deps_prop loop did before A2.

function M.emit_causals(p)
    local m = M.models[p]
    if not m or not m.causals then return end
    local lines = {}
    for _, c in ipairs(m.causals) do
        -- Use ~ (expl3 letter-cat space) instead of literal spaces so
        -- pgfkeys sees `bend~left=30` with the space preserved when
        -- the tokens are scanned inside \ExplSyntaxOn.  Without this,
        -- expl3-mode scanning drops the literal space → `bendleft=30`
        -- → "unknown key" pgfkeys error.
        local edge
        if c.bend == "left" then
            edge = string.format("(%s)~to[bend~left=30]~(%s)", c.src, c.tgt)
        elseif c.bend == "right" then
            edge = string.format("(%s)~to[bend~right=30]~(%s)", c.src, c.tgt)
        else
            edge = string.format("(%s)~--~(%s)", c.src, c.tgt)
        end
        local target_tl = c.tgt_is_valve
            and "\\l__numodel_late_causals_tl"
            or  "\\g__numodel_graphic_tl"
        local mode = c.tgt_is_valve and "put" or "gput"
        lines[#lines+1] = string.format(
            "\\tl_%s_right:Nn %s { \\draw~[causal]~%s~; }",
            mode, target_tl, edge)
    end
    table.insert(lines, 1, "\\ExplSyntaxOn")
    lines[#lines+1] = "\\ExplSyntaxOff"
    tex.print(lines)
end
