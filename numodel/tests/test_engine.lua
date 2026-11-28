-- test_engine.lua — the Lua engine (engine=lua) computes in floats, as
-- l3fp does: Lua 5.3 integers would wrap around without a warning.

local function model(p, vars)
    numodel.models[p] = nil
    numodel.init_prefix(p)
    for _, name in ipairs(vars) do
        numodel.register(p, name)
        numodel.set_meta(p, name, { type = "aux", text = name })
    end
    return p
end

local function run(p, rules, stop, init, maxiter)
    local c, why = numodel.compile_model(p, rules, stop)
    if not c then error(why) end
    local steps, v = numodel.run_compiled(p, c, init, maxiter or 1000, true)
    return steps, v
end

return {
    name = "engine",
    run = function(ctx)
        ------------------------------------------------------------
        -- 1. Doubling from a whole start value: 2^70 after 70 steps,
        --    not 0 (integers wrapped after 64).
        ------------------------------------------------------------
        local p = model("eng", { "engT", "engN" })
        local steps, v = run(p,
            { { "engN", "\\engN *2" }, { "engT", "\\engT +1" } },
            "\\engT >= 70", { engT = "0", engN = "1" })
        ctx.assert_eq("doubling steps", 71, steps)
        ctx.assert_eq("doubling value", 2.0^70, v.engN)
        ctx.assert_eq("doubling is a float", "float", math.type(v.engN))
        ctx.assert_eq("counter is a float", "float", math.type(v.engT))

        ------------------------------------------------------------
        -- 2. fact(21) does not fit a 64-bit integer.
        ------------------------------------------------------------
        p = model("engf", { "engfT", "engfF" })
        steps, v = run(p,
            { { "engfF", "fact(21)" }, { "engfT", "\\engfT +1" } },
            "\\engfT >= 1", { engfT = "0", engfF = "0" })
        ctx.assert_eq("fact(21)", true,
            math.abs(v.engfF - 51090942171709440000) < 1e5)

        ------------------------------------------------------------
        -- 3. Products of whole numbers in one rule.
        ------------------------------------------------------------
        p = model("engp", { "engpT", "engpX" })
        steps, v = run(p,
            { { "engpX", "3037000500 * 3037000500" },
              { "engpT", "\\engpT +1" } },
            "\\engpT >= 1", { engpT = "0", engpX = "0" })
        ctx.assert_eq("big product", 3037000500.0 * 3037000500.0, v.engpX)
        ctx.assert_eq("big product positive", true, v.engpX > 0)
    end,
}
