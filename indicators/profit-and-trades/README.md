# Profit & Trades

**Version 1.11** — MetaTrader 5 indicator by Enrique Briceno.

Displays the current trading day's **realized profit or loss**, **number of entries**, **winning closes**, and **losing closes** on the main chart. It is an informational tool: it does **not** open, close, or manage trades.

## Display

Example:

```text
-2,207 (11) 2,9
```

| Part | Meaning | Default color |
| --- | --- | --- |
| `-2,207` | Today's realized net P/L (rounded to whole account-currency units) | OrangeRed when negative; black when zero or positive |
| `(11)` | Entry orders placed today | Black |
| `2` | Profitable closing orders today | Black |
| `9` | Losing closing orders exceeding the configurable loss threshold | OrangeRed |

The trade counts are not necessarily equal: entries are **opening orders**, while wins and losses are based on **closing orders**. For example, some entries may still be open, or positions opened previously may close today. Closing orders at zero or with a small negative result within the configured loss threshold are excluded from both the winning and losing counts (classified as break-even for these counters). Their realized amounts still affect daily profit.

## Default inputs

| Input | Default | Description |
| --- | --- | --- |
| Count current chart symbol only | `false` | `false`: all instruments on the trading account; `true`: only the chart symbol |
| Stop Loss threshold | `5.0` | In account currency. Only a net closing-order result **strictly below** `-5.0` counts as a loss. Must be nonnegative. |
| Text position | Bottom right | Choose bottom right or bottom left |
| Font size | `10` | Valid range: 6–150 |
| Positive profit color | `clrBlack` | Profit is zero or higher |
| Negative profit color | `clrOrangeRed` | Profit is below zero |
| Total trades color | `clrBlack` | Entry count in parentheses (and separator) |
| Positive trades color | `clrBlack` | Winning closing-order count |
| Negative trades color | `clrOrangeRed` | Losing closing-order count |

The display uses Arial and Arial Black for emphasized values. It refreshes every **5 seconds** via an MT5 timer, even when no new market tick arrives. On each new broker-server calendar day, it rebuilds its chart labels to avoid overlaps with the prior day's values.

## How the calculations work

- **Trading day:** From **00:00 broker server time** to the current server time. This is not necessarily midnight in your local time zone or the reset time of a prop-firm risk limit.
- **Profit:** Sums realized profit/loss, swap, commissions, and fees from trade deals recorded today. For account-wide mode, certain separately posted commission deals are also included. Deposits, withdrawals, and floating P/L on open positions are excluded.
- **Entries:** Counts each distinct entry order once, including reversal entry events. Multiple fills of the same order count as one entry.
- **Wins / losses:** Groups closing deals by closing order and checks the net result. A result **above zero** counts as a win; a result **strictly below the negative Stop Loss threshold** counts as a loss; the rest count as break-even for these counters. With the default threshold of 5 account-currency units, `-3`, `-5` and `0` do not count as losses, but `-6` does. Partial closes submitted as separate orders can count separately. This is classification by monetary result, **not confirmation that a broker Stop Loss order was triggered**.
- **Scope:** By default, totals reflect the **whole account**, even when the indicator is attached to one instrument's chart. Set *Count current chart symbol only* to `true` for chart-symbol totals.

Because commissions may be posted separately or on entry, the displayed daily profit and the win/loss classification may not attribute every cost to the same closing order.

## Installation

1. Download [Profit & Trades.mq5](Profit%20%26%20Trades.mq5).
2. In MetaTrader 5 desktop, select **File > Open Data Folder**.
3. Open `MQL5/Indicators` and copy the `.mq5` file there.
4. Open it in **MetaEditor 5** and press **F7** to compile.
5. In MT5, refresh **Navigator > Indicators** and attach **Profit & Trades** to a chart.
6. Adjust the settings under the indicator's **Inputs** tab.

If replacing an earlier version, remove the old indicator from the chart before attaching the new one.

## Limitations and troubleshooting

- **Daily reset:** The history query uses broker-server midnight. v1.11 rebuilds the five chart labels when the server date changes, and clears old `ProfitTrades_` chart labels during initialization and removal. If old text still appears, remove the indicator, inspect chart objects with **Ctrl+B**, and check for orphaned labels. Test the behavior over a date change in MT5.
- **No trading-risk enforcement:** The values are for display only. Do not rely on them to enforce FTMO or other prop-firm limits.
- **History availability:** The results depend on account history returned by your broker and the broker's way of recording deals, fees, and partial fills.
- **Testing:** Verify the displayed results against MT5's **History** tab for your broker and account type.

## License

Copyright (c) 2026 Enrique Briceno.

MIT. See the [repository license](../../LICENSE).
