# Profit & Trades

**Version 1.14** — MetaTrader 5 indicator by Enrique Briceno.

Displays today's **realized profit/loss**, **number of entry orders**, and the number of **positive** and **negative** closing orders. The indicator shows the values directly on an MT5 chart; it does **not** open, close or manage trades.

## Display

Example (figures are illustrative):

```text
Profit:    -2,207
Trades:        11
Positive:       2
Negative:       9
```

The layout has four rows, aligned in two columns. The default position is **bottom-right**; bottom-left is also available. Positive counts use regular Arial, while negative counts and a negative profit amount are emphasized with Arial Black.

The colors are adjustable. By default, negative profit and negative trades are **OrangeRed**; positive profit, entry count and positive trades are **black**.

## Inputs

| Input | Default | Description |
| --- | --- | --- |
| Count current chart symbol only | `false` | `false`: all instruments on the trading account; `true`: only the chart symbol |
| Stop Loss threshold | `99.0` | Account-currency units. A closing order counts as negative only when its net result is **strictly below** `-99.0`. |
| Take Profit threshold | `99.0` | Account-currency units. A closing order counts as positive only when its net result is **strictly above** `99.0`. |
| Text position | Bottom right | Bottom right or bottom left |
| Font size | `9` | Size in points; supported range: 6–150 |
| Positive profit color | `clrBlack` | Profit is zero or higher |
| Negative profit color | `clrOrangeRed` | Profit is below zero |
| Total trades color | `clrBlack` | Number of entries |
| Positive trades color | `clrBlack` | Positive closing-order count |
| Negative trades color | `clrOrangeRed` | Negative closing-order count |

Both thresholds must be nonnegative and may be changed independently. They are **monetary classification thresholds**, not broker Stop Loss/Take Profit orders.

With the default values, a closing result of `+120` counts as positive and `-120` counts as negative; results from `-99` through `+99` (inclusive) count as **break-even for the positive/negative counters**. These results still contribute to daily profit.

## How it works

- **Daily period:** From **00:00 broker-server time** to the current server time. This may differ from local midnight or a prop-firm risk-limit reset time.
- **Profit:** Sums realized profit/loss, swap, commissions and fees from trade deals recorded today. When reporting the whole account, certain separately posted commission deals are also included. Deposits, withdrawals and open-position floating P/L are excluded. The amount is displayed rounded to whole account-currency units.
- **Trades:** Counts distinct entry orders placed today, including reversal entry events. Multiple fills of the same entry order are counted once.
- **Positive / Negative:** Groups closing deals by closing order and compares the net result with the configured thresholds. A closing order at either threshold is classified as break-even. Separate partial-closing orders can count separately.
- **Scope:** By default, all instruments in the trading account are included, regardless of the symbol on the chart.
- **Refresh / reset:** An MT5 timer refreshes the display every **5 seconds**, even when there are no new market ticks. When the broker-server date changes, the indicator rebuilds its eight chart-label objects and clears older `ProfitTrades_` labels.

Because a broker may post commissions separately or on entry, the overall daily result and the result attributed to each closing order can differ.

## Installation

1. Download [Profit & Trades.mq5](Profit%20%26%20Trades.mq5).
2. In MT5 desktop, choose **File > Open Data Folder** and navigate to `MQL5/Indicators`.
3. Copy the `.mq5` file into that folder.
4. Open it in **MetaEditor 5** and press **F7** to compile.
5. In MT5, refresh **Navigator > Indicators** and attach **Profit & Trades** to a chart.
6. Open the **Inputs** tab to configure the thresholds, position, size and colors.

When updating an existing installation, remove the old indicator from the chart before attaching the new version.

## Limitations

This is an informational display, **not a risk-control system**. Do not rely on it to enforce FTMO or other prop-firm limits. Results depend on the broker's deal history, commission posting and treatment of partial fills. Verify the values against MT5's **History** tab for your account.

If any labels remain after removal, open the chart's objects list with **Ctrl+B** and inspect orphaned objects starting with `ProfitTrades_`.

## License

Copyright (c) 2026 Enrique Briceno.

MIT. See the [repository license](../../LICENSE).
