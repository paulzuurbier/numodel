-- test_placement.lua — closed loops, fixed positions and the shared
-- use of a flow variable in auto_layout.

local function setup(prefix, vars, rules)
    numodel.models[prefix] = nil
    numodel.init_prefix(prefix)
    numodel.register(prefix, "Dt")
    numodel.set_meta(prefix, "Dt", { type = "system", text = "dt" })
    for _, v in ipairs(vars) do
        numodel.register(prefix, v[1])
        numodel.set_meta(prefix, v[1], { type = v[2], text = v[1],
                                         gridx = v[3], gridy = v[4] })
    end
    for _, r in ipairs(rules or {}) do
        numodel.add_rule(prefix, r[1],
            (r[2]:gsub("(%a%w*)", "\\%1 ")), "calc")
    end
    return prefix
end

local function pos(p, name)
    local L = numodel.models[p].layout[name] or {}
    return string.format("(%s,%s)", tostring(L.gridx), tostring(L.gridy))
end

local function field(p, name, key)
    return (numodel.models[p].layout[name] or {})[key]
end

return {
    name = "placement",
    run = function(ctx)
        local S, A, C = "stock", "aux", "constant"

        ----------------------------------------------------------------
        -- 1. Two stocks that exchange: the first declared stock stands
        --    on the left, the flow back gets the cell above the valve.
        ----------------------------------------------------------------
        local vars = { {"A",S}, {"B",S}, {"P",A}, {"Q",A} }
        local rules = { {"A", "A - P*Dt + Q*Dt"}, {"B", "B + P*Dt - Q*Dt"} }
        local p = setup("loop", vars, rules)
        numodel.compute_layout(p, "tight", 0)
        ctx.assert_eq("loop A", "(0,0)", pos(p, "A"))
        ctx.assert_eq("loop P", "(1,0)", pos(p, "P"))
        ctx.assert_eq("loop B", "(2,0)", pos(p, "B"))
        ctx.assert_eq("loop Q", "(1,1)", pos(p, "Q"))
        ctx.assert_eq("loop return flow", true,
            numodel.models[p].flows.return_flow.Q)
        ctx.assert_eq("loop no second return", nil,
            numodel.models[p].flows.return_flow.P)

        -- The other declaration order turns the loop around.
        p = setup("loop", { {"B",S}, {"A",S}, {"P",A}, {"Q",A} }, rules)
        numodel.compute_layout(p, "tight", 0)
        ctx.assert_eq("loop swapped B", "(0,0)", pos(p, "B"))
        ctx.assert_eq("loop swapped A", "(2,0)", pos(p, "A"))
        ctx.assert_eq("loop swapped P on top", "(1,1)", pos(p, "P"))

        -- edu: the valve above the row, the variable a node beside it.
        p = setup("loop", vars, rules)
        numodel.compute_layout(p, "edu", 0)
        ctx.assert_eq("loop edu valve x", 1, field(p, "Q", "vpos_x"))
        ctx.assert_eq("loop edu valve y", 1, field(p, "Q", "vpos_y"))
        ctx.assert_eq("loop edu node", "(2,1)", pos(p, "Q"))

        ----------------------------------------------------------------
        -- 2. A loop of three: the cells between the outer stocks are
        --    taken, those above the outer stocks are free.
        ----------------------------------------------------------------
        p = setup("sirs", { {"S",S}, {"I",S}, {"R",S},
                            {"X",A}, {"Y",A}, {"Z",A}, {"H",A}, {"G",A} },
                  { {"S", "S - X*Dt + Z*Dt"}, {"I", "I + X*Dt - Y*Dt"},
                    {"R", "R + Y*Dt - Z*Dt"} })
        numodel.compute_layout(p, "tight", 0)
        ctx.assert_eq("sirs Z", "(2,1)", pos(p, "Z"))
        ctx.assert_eq("sirs aux above S", "(0,1)", pos(p, "H"))
        ctx.assert_eq("sirs aux above R", "(4,1)", pos(p, "G"))

        ----------------------------------------------------------------
        -- 3. A return valve keeps row 1 from being empty: the constants
        --    go one row up.
        ----------------------------------------------------------------
        p = setup("lc", { {"A",S}, {"B",S}, {"P",A}, {"Q",A}, {"K",C} },
                  rules)
        numodel.compute_layout(p, "tight", 0)
        ctx.assert_eq("loop constant row", "(0,2)", pos(p, "K"))

        ----------------------------------------------------------------
        -- 4. gridmaxx: a loop keeps the row above it for its valve.
        ----------------------------------------------------------------
        p = setup("lw", { {"X",S}, {"A",S}, {"B",S}, {"P",A}, {"Q",A} },
                  rules)
        numodel.compute_layout(p, "tight", 4)
        ctx.assert_eq("wrapped loop A", "(0,0)", pos(p, "A"))
        ctx.assert_eq("wrapped loop Q", "(1,1)", pos(p, "Q"))
        ctx.assert_eq("wrapped earlier stock", "(0,2)", pos(p, "X"))

        ----------------------------------------------------------------
        -- 5. Fixed stock in column 0: the valve is drawn, the diagram
        --    moves to the right.
        ----------------------------------------------------------------
        p = setup("g0", { {"S",S,0,0}, {"F",A} }, { {"S", "S + F*Dt"} })
        numodel.compute_layout(p, "tight", 0)
        ctx.assert_eq("column 0 valve", "(0,0)", pos(p, "F"))
        ctx.assert_eq("column 0 stock", "(1,0)", pos(p, "S"))

        ----------------------------------------------------------------
        -- 6. gridx without gridy: the row of the type.
        ----------------------------------------------------------------
        p = setup("gx", { {"S",S,3}, {"H",A,1}, {"K",C,2} })
        numodel.compute_layout(p, "tight", 0)
        ctx.assert_eq("gridx only stock", "(3,0)", pos(p, "S"))
        ctx.assert_eq("gridx only aux", "(1,1)", pos(p, "H"))
        ctx.assert_eq("gridx only constant", "(2,2)", pos(p, "K"))

        ----------------------------------------------------------------
        -- 6a. -1 is a position like any other; automatic is no key
        --     (from TeX: an empty string).  Left of column 0 the
        --     diagram moves right; below row 0 nothing moves.
        ----------------------------------------------------------------
        p = setup("neg", { {"H",A,-1,1}, {"K",C,0,2}, {"G",A,2,-1} })
        numodel.compute_layout(p, "tight", 0)
        ctx.assert_eq("gridx -1", "(0,1)", pos(p, "H"))
        ctx.assert_eq("gridx 0 next to it", "(1,2)", pos(p, "K"))
        ctx.assert_eq("gridy -1", "(3,-1)", pos(p, "G"))
        p = setup("negs", { {"H",A,"-1","1"}, {"K",C,"",""}, {"G",A,"-2"} })
        numodel.compute_layout(p, "tight", 0)
        ctx.assert_eq("gridx '-1' from TeX", "(1,1)", pos(p, "H"))
        ctx.assert_eq("gridx -2 on its row", "(0,1)", pos(p, "G"))
        ctx.assert_eq("empty from TeX is automatic", "(2,1)", pos(p, "K"))

        ----------------------------------------------------------------
        -- 6b. A chain is placed as one block: nothing between its valve
        --     and its stock.  Skydiver: H fixed, chain A -> V automatic;
        --     H drains through V (stock as flow, unnamed outflow valve).
        --     The open outflow of H and the open inflow of V keep an
        --     empty column between them; in forrester (clouds) too.
        ----------------------------------------------------------------
        local sky_vars = function(x)
            return { {"V",S}, {"H",S,x,0}, {"A",A} }
        end
        local sky_rules = { {"V", "V + A*Dt"}, {"H", "H - V*Dt"} }
        p = setup("sky1", sky_vars(1), sky_rules)
        numodel.compute_layout(p, "tight", 0)
        ctx.assert_eq("block: valve of H", 2, field(p, "H", "so_gridx"))
        ctx.assert_eq("block: A after a gap", "(4,0)", pos(p, "A"))
        ctx.assert_eq("block: V next to A", "(5,0)", pos(p, "V"))
        p = setup("sky0", sky_vars(0), sky_rules)
        numodel.compute_layout(p, "tight", 0)
        ctx.assert_eq("gap after the open outflow", "(3,0)", pos(p, "A"))
        ctx.assert_eq("V", "(4,0)", pos(p, "V"))
        numodel.compute_layout(p, "forrester", 0)
        ctx.assert_eq("forrester: V", "(4,0)", pos(p, "V"))
        ctx.assert_eq("no overlaps", 0, #numodel.models[p].overlaps)

        ----------------------------------------------------------------
        -- 6c. Overlapping fixed positions are recorded (and reported).
        ----------------------------------------------------------------
        p = setup("ovl", { {"P",A,1,1}, {"Q",A,1,1} })
        numodel.compute_layout(p, "tight", 0)
        local o = numodel.models[p].overlaps[1] or {}
        ctx.assert_eq("two on one cell",
            "1,1 P Q", string.format("%s,%s %s %s", o.x, o.y, o.a, o.b))
        p = setup("ovl2", { {"H",S,1,0}, {"V",S}, {"W",A,2,0} }, sky_rules)
        numodel.compute_layout(p, "tight", 0)
        o = numodel.models[p].overlaps[1] or {}
        ctx.assert_eq("on the valve cell of a fixed stock",
            "2,0 W H__so", string.format("%s,%s %s %s", o.x, o.y, o.a, o.b))

        ----------------------------------------------------------------
        -- 6b. A position that is not a whole number: drawn exactly,
        --     taking the nearest cell, or both from 1/4 to 3/4.
        ----------------------------------------------------------------
        local function cells(v) return table.concat(numodel.grid_cells(v), ",") end
        ctx.assert_eq("cells 1", "1", cells(1))
        ctx.assert_eq("cells 1.1", "1", cells(1.1))
        ctx.assert_eq("cells 1.25", "1,2", cells(1.25))
        ctx.assert_eq("cells 1.5", "1,2", cells(1.5))
        ctx.assert_eq("cells 1.75", "1,2", cells(1.75))
        ctx.assert_eq("cells 1.8", "2", cells(1.8))
        ctx.assert_eq("cells -0.5", "-1,0", cells(-0.5))
        p = setup("fr", { {"A",S}, {"B",S}, {"C",S}, {"H",A,1.5,1},
                          {"X",A}, {"Y",A}, {"Z",A} })
        numodel.compute_layout(p, "tight", 0)
        ctx.assert_eq("fraction drawn exactly", "(1.5,1)", pos(p, "H"))
        ctx.assert_eq("aux before it", "(0,1)", pos(p, "X"))
        ctx.assert_eq("aux skips both cells", "(3,1)", pos(p, "Y"))
        p = setup("fr2", { {"A",S}, {"H",A,1.1,1}, {"X",A}, {"Y",A} })
        numodel.compute_layout(p, "tight", 0)
        ctx.assert_eq("1.1 frees column 2", "(2,1)", pos(p, "Y"))
        -- a fixed stock between columns: its valve too
        p = setup("fr3", { {"S",S,1.5,0}, {"F",A}, {"T",S} },
                  { {"S", "S + F*Dt"} })
        numodel.compute_layout(p, "tight", 0)
        ctx.assert_eq("fixed stock between", "(1.5,0)", pos(p, "S"))
        ctx.assert_eq("its valve", "(0.5,0)", pos(p, "F"))
        ctx.assert_eq("auto stock after both", "(3,0)", pos(p, "T"))

        ----------------------------------------------------------------
        -- 7. The cell of an unnamed valve of a fixed stock stays free.
        ----------------------------------------------------------------
        p = setup("r1", { {"N",S,1,0}, {"M",S}, {"G",C} },
                  { {"N", "N + G*N*Dt"} })
        numodel.compute_layout(p, "tight", 0)
        ctx.assert_eq("unnamed in-valve cell", 0, field(p, "N", "sv_gridx"))
        ctx.assert_eq("auto stock skips it", "(2,0)", pos(p, "M"))
        p = setup("r2", { {"N",S,0,0}, {"M",S}, {"G",C} },
                  { {"N", "N - G*N*Dt"} })
        numodel.compute_layout(p, "tight", 0)
        ctx.assert_eq("unnamed out-valve cell", 1, field(p, "N", "so_gridx"))
        ctx.assert_eq("auto stock skips it too", "(2,0)", pos(p, "M"))

        ----------------------------------------------------------------
        -- 8. gridmaxx with a fixed variable: a row moves past it.
        ----------------------------------------------------------------
        p = setup("w", { {"A",S}, {"B",S}, {"C",S}, {"H",A,0,1} })
        numodel.compute_layout(p, "tight", 2)
        ctx.assert_eq("fixed stays", "(0,1)", pos(p, "H"))
        ctx.assert_eq("row jumps over it", "(0,2)", pos(p, "A"))
        ctx.assert_eq("last on row 0", "(0,0)", pos(p, "C"))

        ----------------------------------------------------------------
        -- 9. A block wider than gridmaxx on the first row: no empty row.
        ----------------------------------------------------------------
        p = setup("wo", { {"S",S}, {"F",A}, {"G",A}, {"H",A} },
                  { {"S", "S + F*Dt - G*Dt"} })
        numodel.compute_layout(p, "tight", 2)
        ctx.assert_eq("oversized stays on row 0", "(1,0)", pos(p, "S"))
        ctx.assert_eq("aux right above", "(0,1)", pos(p, "H"))

        ----------------------------------------------------------------
        -- 10. A named outflow counts once in the width of the stock row.
        ----------------------------------------------------------------
        p = setup("w5", { {"S",S}, {"G",A}, {"K",C}, {"L",C}, {"M",C},
                          {"N",C}, {"O",C} }, { {"S", "S - G*Dt"} })
        numodel.compute_layout(p, "tight", 0)
        ctx.assert_eq("row ends under the last constant", "(4,0)",
            pos(p, "G"))

        ----------------------------------------------------------------
        -- 11. One variable, two flows.
        ----------------------------------------------------------------
        -- other factor: the outflow gets an unnamed valve
        p = setup("f1", { {"E",S}, {"Q",S}, {"P",A} },
                  { {"E", "E - 2*P*Dt"}, {"Q", "Q + 3*P*Dt"} })
        numodel.compute_layout(p, "tight", 0)
        local F = numodel.models[p].flows
        ctx.assert_eq("mismatch unnamed valve", "P",
            F.stock_phantom_outvalve.E)
        ctx.assert_eq("mismatch no outflow", nil, F.outflow.E)
        -- second inflow of a between-flow
        p = setup("f2", { {"A",S}, {"B",S}, {"C",S}, {"F",A} },
                  { {"A", "A - F*Dt"}, {"B", "B + F*Dt"}, {"C", "C + F*Dt"} })
        numodel.compute_layout(p, "tight", 0)
        F = numodel.models[p].flows
        ctx.assert_eq("between keeps extra target", "C",
            F.valve_extra_targets.F[1])
        -- second source of a between-flow
        p = setup("f3", { {"A",S}, {"Q",S}, {"B",S}, {"F",A} },
                  { {"A", "A - F*Dt"}, {"Q", "Q - F*Dt"}, {"B", "B + F*Dt"} })
        numodel.compute_layout(p, "tight", 0)
        F = numodel.models[p].flows
        ctx.assert_eq("between source", "A", F.between_valve.F)
        ctx.assert_eq("extra source", "Q", F.outvalve_extra_sources.F[1])
        ctx.assert_eq("extra source no own valve", nil, F.outvalve_for.F)

        ----------------------------------------------------------------
        -- 11b. The same term in two rules without a flow variable: one
        --      valve without a name, in the cell between the stocks.
        ----------------------------------------------------------------
        local function ub(name, rule_a, rule_b, list)
            local q = setup("ub", { {"A",S}, {"B",S}, {"K",C} },
                            { {"A", rule_a}, {"B", rule_b} })
            numodel.compute_layout(q, "tight", 0)
            local G = numodel.models[q].flows
            ctx.assert_eq(name .. " one flow", list,
                G.unnamed_between.A__ub)
            ctx.assert_eq(name .. " source", "A", G.between_valve.A__ub)
            ctx.assert_eq(name .. " target", "B", G.between_target.A__ub)
            ctx.assert_eq(name .. " no valve of its own", nil,
                G.stock_phantom_outvalve.A)
            ctx.assert_eq(name .. " nor there", nil,
                G.stock_phantom_valve.B)
            ctx.assert_eq(name .. " A", "(0,0)", pos(q, "A"))
            ctx.assert_eq(name .. " valve", "(1,0)", pos(q, "A__ub"))
            ctx.assert_eq(name .. " B", "(2,0)", pos(q, "B"))
            return q
        end
        ub("k*A", "A - K*A*Dt", "B + K*A*Dt", "A,K")
        ub("A", "A - A*Dt", "B + A*Dt", "A")
        ub("difference", "A - (A - B)*K*Dt", "B + (A - B)*K*Dt", "A,B,K")
        ub("no variable", "A - 2*Dt", "B + 2*Dt", "")
        -- other factor: two valves, as before
        p = setup("ub2", { {"A",S}, {"B",S}, {"K",C} },
                  { {"A", "A - 2*K*A*Dt"}, {"B", "B + 3*K*A*Dt"} })
        numodel.compute_layout(p, "tight", 0)
        F = numodel.models[p].flows
        ctx.assert_eq("other factor no pair", nil, next(F.unnamed_between))
        ctx.assert_eq("other factor out-valve", "A,K",
            F.stock_phantom_outvalve.A)
        -- a loop of two such flows: the second is the return flow
        p = setup("ub3", { {"A",S}, {"B",S}, {"K",C}, {"L",C} },
                  { {"A", "A - K*A*Dt + L*B*Dt"},
                    {"B", "B + K*A*Dt - L*B*Dt"} })
        numodel.compute_layout(p, "tight", 0)
        F = numodel.models[p].flows
        ctx.assert_eq("unnamed loop", true, F.return_flow.B__ub)
        ctx.assert_eq("unnamed return valve", "(1,1)", pos(p, "B__ub"))
        ctx.assert_eq("unnamed loop constants", "(0,2)", pos(p, "K"))
        -- gridmaxx moves the valve along
        p = setup("ub4", { {"X",S}, {"A",S}, {"B",S}, {"K",C} },
                  { {"A", "A - K*A*Dt"}, {"B", "B + K*A*Dt"} })
        numodel.compute_layout(p, "tight", 3)
        ctx.assert_eq("wrapped unnamed A", "(0,0)", pos(p, "A"))
        ctx.assert_eq("wrapped unnamed valve", "(1,0)", pos(p, "A__ub"))
        ctx.assert_eq("wrapped earlier stock", "(0,1)", pos(p, "X"))

        ----------------------------------------------------------------
        -- 11c. Fixed positions reproduce the automatic layout: every
        --      placed variable fixed where the automatic layout put it
        --      (what \exportmodel[positions=fixed] writes) gives the
        --      same dump_layout.
        ----------------------------------------------------------------
        local function fixed_again(label, vars, rules, style)
            local q = setup("fa", vars, rules)
            numodel.compute_layout(q, style, 0)
            local m = numodel.models[q]
            local before = numodel.dump_layout(q)
            local fixed = {}
            for _, v in ipairs(vars) do
                local L = m.layout[v[1]] or {}
                if v[2] ~= "system" and L.gridx
                   then
                    fixed[#fixed + 1] = { v[1], v[2], L.gridx, L.gridy }
                else
                    fixed[#fixed + 1] = { v[1], v[2] }
                end
            end
            q = setup("fa", fixed, rules)
            numodel.compute_layout(q, style, 0)
            ctx.assert_eq("fixed again: " .. label .. " (" .. style .. ")",
                before, numodel.dump_layout(q))
        end
        local cases = {
            { "fall", { {"V",S}, {"Y",S}, {"G",C} },
              { {"V", "V + G*Dt"}, {"Y", "Y + V*Dt"} } },
            { "two-way", { {"A",S}, {"B",S}, {"P",A}, {"Q",A}, {"K",C} },
              { {"P", "K*A"}, {"Q", "K*B"},
                {"A", "A - P*Dt + Q*Dt"}, {"B", "B + P*Dt - Q*Dt"} } },
            { "sirs", { {"S",S}, {"I",S}, {"R",S}, {"X",A}, {"Y",A},
                        {"Z",A}, {"H",A} },
              { {"S", "S - X*Dt + Z*Dt"}, {"I", "I + X*Dt - Y*Dt"},
                {"R", "R + Y*Dt - Z*Dt"} } },
            { "unnamed loop", { {"A",S}, {"B",S}, {"K",C}, {"L",C} },
              { {"A", "A - K*A*Dt + L*B*Dt"}, {"B", "B + K*A*Dt - L*B*Dt"} } },
            { "shared", { {"P",S}, {"Q",S}, {"R",S}, {"F",A}, {"G",A} },
              { {"P", "P + F*Dt"}, {"Q", "Q + F*Dt - G*Dt"},
                {"R", "R - G*Dt"} } },
            { "named and unnamed out", { {"H",S}, {"V",S}, {"F",A} },
              { {"H", "H - V*Dt - F*Dt"} } },
            { "between and extra", { {"A",S}, {"B",S}, {"C",S}, {"F",A} },
              { {"A", "A - F*Dt"}, {"B", "B + F*Dt"}, {"C", "C + F*Dt"} } },
        }
        for _, c in ipairs(cases) do
            fixed_again(c[1], c[2], c[3], "tight")
            fixed_again(c[1], c[2], c[3], "edu")
        end

        ----------------------------------------------------------------
        -- 12. Arrows go around what is in the way.
        ----------------------------------------------------------------
        local function bend_of(p, src, tgt)
            for _, c in ipairs(numodel.models[p].causals) do
                if c.src == src and c.tgt == tgt then return c.bend end
            end
        end
        p = setup("c1", { {"S",S}, {"H",A}, {"K",C} },
                  { {"S", "S + K*H*Dt"} })
        numodel.compute_layout(p, "tight", 0)
        ctx.assert_eq("to an unnamed valve", "left",
            bend_of(p, "K", "S__sv"))
        ctx.assert_eq("straight when free", "none",
            bend_of(p, "H", "S__sv"))
        p = setup("c2", { {"S",S}, {"H",A}, {"L",C} },
                  { {"S", "S + L*Dt"}, {"H", "L*2"} })
        numodel.compute_layout(p, "edu", 0)
        ctx.assert_eq("from a variable to its valve", "left",
            bend_of(p, "L", "L__v"))
    end,
}
