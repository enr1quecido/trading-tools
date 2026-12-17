# FTMO Risk & Volume

A native MetaTrader 5 chart indicator by Enrique Briceno. Version 1.13 displays two fixed daily reference volumes for DAX (GER40.cash), in black, without on-chart warning messages. It does not open, modify, block or close trades.

## Requirements

- MetaTrader 5 desktop and MetaEditor.
- GER40.cash on an FTMO 2-Step USD or EUR account, with a verified original account size.
- Reliable broker contract specifications, quotes and account history.

## Installation

1. Download [FTMO Risk & Volume.mq5](FTMO%20Risk%20%26%20Volume.mq5).
2. In MT5, select **File > Open Data Folder** and copy the file to **MQL5/Indicators**.
3. Open the source in MetaEditor and compile with F7.
4. Refresh Navigator and attach the indicator to a GER40.cash chart. Check the phase and inputs before use.

## Account setup (once per account)

1. Connect to the intended FTMO account.
2. In the indicator Inputs, enter the current account number in **Save settings for account login**.
3. Set **Initial account size** to the original funded amount in the account currency (e.g. 10,000 EUR or 100,000 USD), not the current balance. Set the phase and risk inputs.
4. Click OK and verify the displayed volumes. Reopen Inputs, set **Save settings for account login** back to 0 and click OK.
5. Repeat for each account. The indicator loads the saved profile for the active account and keeps each account's daily plan separate.

Risk profile changes may be blocked while a daily plan exists to prevent an intraday reset. Existing compatible account profiles are retained.

## Daily use

The chart displays only two black labels, for example:

```text
M1: 15.1 lots
M5: 7.5 lots
```

- **M1:** position size calculated using a 20-point DAX stop-loss reference.
- **M5:** half of M1, rounded down to the supported volume grid (equivalent to a 40-point reference before rounding and costs).
- Both reference volumes are locked for the FTMO day using the verified midnight balance and the first valid sizing data. The plan persists across restarts and timeframe changes on the same PC.
- The indicator can display a verified plan during open trades and can initialize during an open trade when history and market data are valid. If no verified plan can be obtained, the two labels show `--`.
- Safety diagnostics are recorded in the Experts log, not displayed as warnings on the chart.

A DAX point means a price change of 1.00, not an internal MT5 point.

## Default inputs

| Input | Default |
|---|---|
| Label position | Bottom left |
| Save settings for account login | 0 (load saved profile) |
| Initial account size | 100,000 (account currency) |
| Safety reserve | 0.50% of initial size |
| FTMO phase | Challenge (Verification and Funded also available) |
| Maximum qualifying losses / budget divisor | 4 |
| Strict loss threshold | EUR 100 |
| Commission and fees (account currency/lot) | 0.00 |
| Extra adverse execution distance (DAX points) | 0.0 |

## Risk model

The personal daily risk caps are 2% (Challenge), 1.5% (Verification) and 1% (Funded) of the original account size. The model reduces risk progressively as the remaining total loss allowance falls and near evaluation profit targets. It uses a configurable safety reserve (default 0.50%), a total equity floor of 90% of initial size and a daily loss allowance of 5% of initial size for the specified 2-Step model. All monetary limits scale in the account currency.

The morning budget divided by the configured maximum qualifying losses determines the reference risk per entry. This is not a cap on the number of entries. Broker specifications, costs, volume limits and margin estimates affect the initial sizing. When initialized during an open trade or pending order, the reference plan uses the starting balance as an estimated margin allowance rather than current free margin.

**Rule B:** A closed net loss counts only if it strictly exceeds the EUR threshold and leaves cumulative realized daily P/L negative at that close. The default maximum is four such losses, consecutive or otherwise. Losses while daily P/L remains non-negative do not count. The independent personal equity floor and official limits still matter. The user must observe these restrictions manually.

## Limitations

This is a read-only sizing aid, not a guarantee of execution, risk or FTMO compliance. Fixed reference lots are not authorization to place another order. Actual stop distance, floating P/L, free margin, conversion rates, fees, slippage and gaps can change the risk. Check actual exposure and Account MetriX before each entry. A stop wider than the reference can exceed the planned per-entry risk. The indicator neither enforces daily loss limits nor closes positions. Check the Experts log for diagnostics. Compilation and live behavior of v1.13 have not been independently verified here; validate on demo before relying on it.

## Version history

- **1.13:** Two black labels only; log-only diagnostics; allow first daily plan initialization during an open trade.
- **1.12:** Corrected signed/unsigned comparison warning.
- **1.11:** Fixed daily M1/M5 volumes, persistent daily plans and Rule B loss counting.
- **1.10:** Allocated remaining daily budget across planned entries.
- **1.08:** Added account-specific saved profiles, USD/EUR support, configurable initial account size and percentage safety reserve.
- **1.07:** Added 15-point row; default slippage allowance changed to 0.0.

## License

MIT. See the [repository license](../../LICENSE).
