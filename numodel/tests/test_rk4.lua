-- test_rk4.lua — method=rk4: the numerical result, what a step holds,
-- the rates for \textmodel and the reasons why a model is unsuitable.

-- p: prefix; vars: names without prefix, T is of type system.  In the
-- rules a variable is written @V.
local function model(p, vars, rules, stop)
    numodel.models[p] = nil
    numodel.init_prefix(p)
    for _, name in ipairs(vars) do
        numodel.register(p, p .. name)
        numodel.set_meta(p, p .. name,
            { type = name == "T" and "system" or "aux", text = name })
    end
    local out = {}
    for i, r in ipairs(rules) do
        out[i] = { p .. r[1], (r[2]:gsub("@(%a+)", "\\" .. p .. "%1 ")) }
        numodel.add_rule(p, out[i][1], out[i][2])
    end
    return out, (stop or "@T >= 1"):gsub("@(%a+)", "\\" .. p .. "%1 ")
end

local function run(p, vars, rules, stop, init, maxiter)
    local r, s = model(p, vars, rules, stop)
    local c, problems, notes = numodel.rk4_compile(p, r, s)
    if not c then error(table.concat(problems, "\n")) end
    local full = {}
    for k, v in pairs(init) do full[p .. k] = v end
    local steps, v, hit = numodel.run_rk4(p, c, full, maxiter or 10000)
    return function(n) return v[p .. n] end, steps,
        function(n) return numodel.models[p].steps[p .. n] end, hit, notes
end

local function why(p, vars, rules, stop)
    local r, s = model(p, vars, rules, stop)
    local c, problems = numodel.rk4_compile(p, r, s)
    return c and "suitable" or table.concat(problems, "\n")
end

return {
    name = "rk4",
    run = function(ctx)
        local function near(what, want, got, tol)
            ctx.assert_eq(what .. " (|" .. tostring(got) .. " - "
                .. tostring(want) .. "| < " .. tol .. ")", true,
                math.abs(got - want) < tol)
        end
        local clock = { "T", "@T + @Dt" }

        ------------------------------------------------------------
        -- 1. Exponential decay: one step of h = 0.5 is the Taylor
        --    polynomial of the fourth order, exactly.
        ------------------------------------------------------------
        local v, steps = run("rka", { "T", "Dt", "N" },
            { { "N", "@N - 1 * @N * @Dt" }, clock }, "@T >= 0.5",
            { Dt = 0.5, N = 1 })
        near("one step", 1 - 0.5 + 0.5^2/2 - 0.5^3/6 + 0.5^4/24, v"N", 1e-15)
        ctx.assert_eq("two records", 2, steps)

        ------------------------------------------------------------
        -- 2. Order: half the step, a 16 times smaller error.
        ------------------------------------------------------------
        local function err(dt)
            local w = run("rkb", { "T", "Dt", "V", "U" },
                { { "U", "@U + @V * @Dt" }, { "V", "@V - @U * @Dt" }, clock },
                "@T >= 1.99", { Dt = dt, U = 1 })
            return math.abs(w"U" - math.cos(2))
        end
        local ratio = err(0.1) / err(0.05)
        ctx.assert_eq("fourth order (" .. ratio .. ")", true,
            ratio > 14 and ratio < 18)

        ------------------------------------------------------------
        -- 3. A rate that depends on the time itself: x' = 4 t^3.
        ------------------------------------------------------------
        v = run("rkc", { "T", "Dt", "X" },
            { clock, { "X", "@X + 4 * @T^3 * @Dt" } }, "@T >= 2",
            { Dt = 1 })
        near("time inside a step", 16, v"X", 1e-12)

        ------------------------------------------------------------
        -- 4. Fall with drag against the exact solution, for every
        --    order of the rules; auxiliaries belong to their step.
        ------------------------------------------------------------
        local rules = {
            { "Fw", "@K * @V^2" }, { "A", "@G - @Fw / @M" },
            { "V", "@V + @A * @Dt" }, { "Y", "@Y + @V * @Dt" }, clock }
        local exact = 80 / 0.24
            * math.log(math.cosh and math.cosh(1)
                or (math.exp(1) + math.exp(-1)) / 2)
        local tend = 1 / math.sqrt(9.81 * 0.24 / 80)
        local first
        for i, o in ipairs({ { 1, 2, 3, 4, 5 }, { 5, 4, 3, 2, 1 },
                             { 4, 2, 5, 1, 3 } }) do
            local r = {}
            for j, k in ipairs(o) do r[j] = rules[k] end
            local series
            v, steps, series = run("rkd",
                { "T", "Dt", "M", "G", "K", "V", "Y", "Fw", "A" }, r,
                "@T >= " .. string.format("%.17g", tend * (1 - 1e-9)),
                { Dt = tend / 50, M = 80, G = 9.81, K = 0.24 })
            first = first or v"Y"
            near("fall, order " .. i, exact, v"Y", 1e-6)
            ctx.assert_eq("same result, order " .. i, first, v"Y")
            ctx.assert_eq("a in step 0", 9.81, series"A"[1])
            local V, F = series"V", series"Fw"
            for k = 1, steps do
                if F[k] ~= 0.24 * V[k]^2 then
                    ctx.assert_eq("Fw belongs to v in step " .. k,
                        0.24 * V[k]^2, F[k])
                end
            end
        end

        ------------------------------------------------------------
        -- 5. After RK4 step i shows step i, also with row=state; after
        --    an Euler run the row of an auxiliary shifts again.
        ------------------------------------------------------------
        ctx.assert_eq("flag set", true, numodel.models.rkd.same_step)
        numodel.init("rkd")
        ctx.assert_eq("flag cleared by init", nil,
            numodel.models.rkd.same_step)

        ------------------------------------------------------------
        -- 6. Conditional stock and the iteration limit.
        ------------------------------------------------------------
        local cond = { { "X", "@T < 5 ? @X + 2 * @Dt : @X" }, clock }
        v = run("rke", { "T", "Dt", "X" }, cond, "@T >= 10",
            { Dt = 1, X = 1 })
        near("conditional stock", 11, v"X", 2)
        local _, n, _, hit = run("rke", { "T", "Dt", "X" }, cond, "@T >= 10",
            { Dt = 1 }, 3)
        ctx.assert_eq("limit", "4 true", n .. " " .. tostring(hit))

        ------------------------------------------------------------
        -- 7. Rates for \textmodel.
        ------------------------------------------------------------
        local function rate(expr)
            model("rkf", { "T", "Dt", "X", "A", "B" },
                { { "X", expr }, clock })
            numodel.rk4_prepare_view("rkf")
            local e = numodel.rk4_view and numodel.rk4_view.rkfX
            if not e then return table.concat(numodel.rk4_problems, "\n") end
            return (e.all .. (e["true"] and " | " .. e["true"] .. " | "
                .. e["false"] or "")):gsub("\\rkf(%a+)", "@%1")
        end
        for _, t in ipairs({
            { "@X + @A * @Dt", "@A" },
            { "@X + @Dt * @A", "@A" },
            { "@X + (@A - @B) * @Dt", "@A - @B" },
            { "@X - (@A + @B) * @Dt", "-(@A + @B)" },
            { "@X + @A * @Dt - @B * @Dt", "@A - @B" },
            { "@X + (@A - @B) * @Dt - @B * @Dt", "(@A - @B) - @B" },
            { "@X + (@A * @Dt - @B * @Dt)", "@A - @B" },
            { "@X - 0.10 * @X * @Dt", "-0.10 * @X" },
            { "@X + @A / @B * @Dt", "@A/@B" },
            { "@X + @A * @Dt / @B", "@A/@B" },
            { "@X + sin(2 * @T) * @Dt", "sin(2 * @T)" },
            { "@X", "0" },
            { "@X > 0 ? @X - @A * @Dt : @X", "@X > 0 ? -@A : 0 | -@A | 0" },
        }) do
            ctx.assert_eq("rate of " .. t[1], t[2], rate(t[1]))
        end

        ------------------------------------------------------------
        -- 8. Every reason why a model is unsuitable, as a snapshot.
        ------------------------------------------------------------
        local V = { "T", "Dt", "X", "V", "A", "B", "Dv", "Vo" }
        local fall = { "V", "@V + @A * @Dt" }
        local cases = {
            { "no time rule", { fall } },
            { "literal time step", { fall, { "T", "@T + 0.1" } } },
            { "time runs double", { { "T", "@T + 2 * @Dt" } } },
            { "variable time step", { clock, { "Dt", "0.1 * @X" } } },
            { "change per step", { { "Dv", "@A * @Dt" },
                { "V", "@V + @Dv" }, clock } },
            { "no factor dt", { { "V", "@V + @A" }, clock } },
            { "dt squared", { { "X", "@X + @V * @Dt + 0.5 * @A * @Dt^2" },
                clock } },
            { "dt twice", { { "X", "@X + @V * @Dt * @Dt" }, clock } },
            { "factor on the stock", { { "X", "@X * (1 - 0.1 * @Dt)" },
                clock } },
            { "stock with a minus", { { "X", "@A * @Dt - @X" }, clock } },
            { "bounce", { { "V", "@X < 0 ? -@V : @V + @A * @Dt" }, clock } },
            { "reset", { { "X", "@X > 5 ? 0 : @X + @V * @Dt" }, clock } },
            { "two rules", { fall, { "V", "@V - @B * @Dt" }, clock } },
            { "average speed", { { "Vo", "@V" }, fall,
                { "X", "@X + (@V + @Vo) / 2 * @Dt" }, clock } },
            { "quotient of differences", { fall,
                { "A", "(@V - @Vo) / @Dt" }, clock } },
            { "algebraic loop", { { "A", "9.81 - @B" }, { "B", "0.1 * @A" },
                fall, clock } },
            { "dt in the condition", { { "X",
                "@T < @Dt ? @X + @V * @Dt : @X" }, clock } },
            { "random", { { "A", "rand()" }, fall, clock } },
            { "several at once", { { "V", "@V + @A" },
                { "X", "@X > 5 ? 0 : @X + @V * @Dt" }, clock } },
            { "dt in the stop condition", { fall, clock },
                "@T >= 1 - @Dt / 2" },
        }
        local out = {}
        for _, c in ipairs(cases) do
            local w = why("rkg", V, c[2], c[3])
            out[#out + 1] = "== " .. c[1] .. "\n" .. w
        end
        local r = model("rkg", V, cases[14][2])
        local _, _, notes = numodel.rk4_analyse("rkg", r)
        out[#out + 1] = "== note: average speed\n" .. table.concat(notes, "\n")
        r = model("rkg", V, { clock, { "X", "5 * @T" } })
        _, _, notes = numodel.rk4_analyse("rkg", r)
        out[#out + 1] = "== note: no stock\n" .. table.concat(notes, "\n")
        ctx.assert_snapshot("rk4_unsuitable", table.concat(out, "\n") .. "\n")

        ------------------------------------------------------------
        -- 9. The setting: Euler unless the model says otherwise.
        ------------------------------------------------------------
        ctx.assert_eq("default", "euler", numodel.get_model("rkg").method)
        ctx.assert_eq("no line in the dump", nil,
            numodel.dump_model("rkg"):find("method=", 1, true))
        numodel.set_model_setting("rkg", "method", "rk4")
        ctx.assert_eq("set", "rk4", numodel.get_model("rkg").method)
        ctx.assert_eq("a line in the dump", true,
            numodel.dump_model("rkg"):find("method=rk4", 1, true) ~= nil)
    end,
}
