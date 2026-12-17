# FTMO Risk & Volume — v1.15 (experimental)

Native MetaTrader 5 chart indicator by Enrique Briceno for GER40.cash on FTMO 2-Step USD/EUR accounts. This demo branch preserves the working v1.14 on main. The indicator calculates reference lots only; it does not submit, modify, block or close trades.

## Daily use

The chart displays exactly two black labels:

```text
M1 (SL 20): 5.80 lots
M5 (SL 40): 2.90 lots
```

These numbers are illustrative. Use the actual displayed estimate only with the corresponding stop distance. A DAX point is a price change of 1.00, not an internal MT5 point.

Before each entry, read the current volume. If either reference volume is unavailable, or both display zero, do not place a new trade. A stop wider than the reference may exceed the risk cap.

## FTMO 2-Step and personal rules

[FTMO 2-Step](https://ftmo.com/en/2-step-challenge/) and [Trading Objectives](https://ftmo.com/en/trading-objectives/) specify the 10% Challenge target, 5% Verification target, 5% daily loss allowance and 10% static total loss allowance, and four trading days per evaluation phase, without a time limit. Equity includes open P/L and costs. The daily reset follows Prague/Berlin midnight. Check Account MetriX for actual objectives, including minimum days and phase completion; the indicator does not certify compliance.

The original phase-based budget, total and daily equity floors, safety reserve, account profile, and midnight history reconciliation are retained. The stricter personal limits apply on top:

| Experimental personal limit | Fraction of initial account size | 100K account | 10K account |
|---|---:|---:|---:|
| Morning per-entry cap | 0.125% | 125 | 12.50 |
| Daily loss threshold | 0.25% | 250 | 25 |
| Daily realized profit target | 0.50% | 500 | 50 |

Amounts are in the account currency. The morning cap is additionally limited by the existing model budget divided by the configured loss count. A loss counts if its closed net amount reaches the configured EUR threshold, regardless of daily P/L. The four-loss default is unchanged. The fixed EUR 100 threshold is not scaled automatically for smaller accounts; review it separately before using a 10K account.

At each refresh:

- Keep the original morning risk cap; reduce the next-entry allowance when the remaining room is smaller. It can recover to, but never exceed, the morning risk cap.
- Use the stricter equity floor, including the personal loss threshold. Do not credit floating gains as extra personal risk capacity.
- Estimate open DAX exposure to its stops using the current contract and quote, fees and slippage allowance. If pending orders, non-DAX exposure or missing/crossed stops prevent verification, show zero additional lots.
- After the realized daily profit target has been reached, personal/phase equity floor has been breached or the qualifying loss count is reached, show zero lots for the rest of the day. A historical realized peak is reconstructed after restart. Equity breaches observed by the running indicator are persisted in the existing plan. A past floating breach during disconnection cannot be reconstructed from realized history.
- Recalculate broker-rounded M1 and M5 volume; retain the conservative half-M1 rounding for M5. Unavailable data displays `--`. Diagnostics are logged and available in tooltips, not added as a third chart label.

## Installation and testing

1. Download [FTMO Risk & Volume.mq5](FTMO%20Risk%20%26%20Volume.mq5) from this branch.
2. In MT5 choose **File > Open Data Folder** and copy into **MQL5/Indicators** (back up the working version first).
3. Open in MetaEditor and compile with F7. Attach to GER40.cash on a demo FTMO 2-Step account at the start of a new day.
4. Verify account login, account currency, initial capital and phase. Check both volumes after a win, after losses, with a protected open DAX position, after a personal stopping trigger, and after reopening MT5.
5. Existing account profiles and daily plan storage are retained. Do not switch v1.14 and v1.15 back and forth during the same FTMO day: the revised loss count and breach state may make the earlier version reject the shared plan. Restart on a new day if rolling back.

## Existing inputs

| Input | Default |
|---|---|
| Label position | Bottom left |
| Save settings for account login | 0 (load saved profile) |
| Initial account size | 100,000 (account currency) |
| Safety reserve | 0.50% |
| FTMO phase | Challenge |
| Maximum qualifying losses / budget divisor | 4 |
| Minimum qualifying loss | EUR 100 |
| Commission and fees (account currency/lot) | 0.00 |
| Extra adverse execution distance (DAX points) | 0.0 |

To save a profile, set Save settings for account login to the active login, enter initial capital, phase and other risk settings, and apply. Then return that input to 0. Existing saved profiles are loaded per account. The experimental percentage caps are source constants to prevent conflicting chart-specific limits.

## Limitations

This is an experimental risk-sizing aid, not a fully validated backtest or a trade-enforcement system. The prior 14-day analysis used fixed SL reference scenarios because some original stops were unavailable; the 125/250/500 combination is not proven optimal. Floating equity protections are more conservative than the realized-only simulation. Real slippage, gaps, currency changes, costs, and latency can exceed the estimate. The indicator cannot reconstruct floating equity history during a disconnection. Existing limitations on overnight positions, scale-ins/reversals and unreconciled history remain. If the phase target is reached before the required minimum days, consult Account MetriX; this indicator will not recommend another entry automatically.

**Not compiled or tested in MetaTrader 5. Use demo only until validated.**

## License

MIT. See [LICENSE](../../LICENSE).
