# TODO — numodel-bundle

Open work on the bundle itself.  This file is not shipped to CTAN.

## numodel

- **Remove the dead `stock_valve` path.**  `flows.stock_valve` is never
  set: step 2 of `classify_flows` only sets it when the source stock has
  a matching outflow term in `out_terms`, and such a term is never
  recorded there, because the stock itself is excluded as flow variable.
  Between-flows with a stock in the term now go through
  `unnamed_between`.  To remove: the `matched` search in
  `classify_flows`, the references in `auto_layout` and `tex_writeback`,
  and `\__numodel_emit_stock_valve:nn` with
  `\l__numodel_stock_valve_prop` in `numodel.dtx`.  The snapshots print
  an empty `flows.stock_valve:` line, so they change as well.

- **False inflow for a factorised rule.**  `N*(1 - k*dt)` gets an unnamed
  inflow valve with a loop to the stock, next to the real outflow:
  `_distribute_paren_term` splits it into `+N*1` and `-N*k*dt`, and
  `N*1` is not recognised as the term that carries the stock over.
  Expected: only an outflow, as for `N - k*N*dt`.
