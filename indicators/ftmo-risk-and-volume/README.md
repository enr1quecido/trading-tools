# FTMO Risk & Volume

A native MetaTrader 5 chart indicator by Enrique Briceno. Version 1.20 displays four live reference volumes for DAX (GER40.cash) in black. It does not open, modify, block or close trades.

## Requirements

- MetaTrader 5 desktop and MetaEditor.
- GER40.cash on an FTMO server, with one of the two account profiles supported by Risk Management Plan v2.0: 100,000 USD Challenge or 10,000 EUR Funded.
- Reliable broker contract specifications, quotes and account history.

## Installation

1. Download [FTMO Risk & Volume.mq5](FTMO%20Risk%20%26%20Volume.mq5).
2. In MT5, select **File > Open Data Folder** and copy the file to **MQL5/Indicators**.
3. Open the source in MetaEditor and compile with F7.
4. Refresh Navigator and attach the indicator to a GER40.cash chart. Check the phase and inputs before use.

## Account setup (once per account)

1. Connect to the intended account.
2. In the indicator Inputs, enter the current account number in **Save settings for account login**.
3. Set **Initial account size** to the original account amount in its account currency, not the current balance. Select Challenge for the 100,000 USD profile or Funded for the 10,000 EUR profile.
4. Click OK and verify the displayed volumes. Reopen Inputs, set **Save settings for account login** back to 0 and click OK.
5. Repeat for the other supported account. The indicator loads the saved profile for the active account and keeps each account's daily safety state separate.

Risk profile changes may be blocked while a daily plan exists to prevent an intraday reset. Version 1.20 retains the v1.17 profile and daily safety file formats and filenames.

## Daily use

The chart displays four black labels for DAX stop-loss distances of 20, 30, 40 and 50 points:

```text
M5 (20 SL): xx.x FTMO units
M5 (30 SL): xx.x FTMO units
M5 (40 SL): xx.x FTMO units
M5 (50 SL): xx.x FTMO units
```

**Important: the displayed FTMO units are a user-defined, display-only conversion (10 FTMO units = 1 native MT5 lot).** For example, an underlying volume of 1.60 MT5 lots is displayed as 16.0 FTMO units. This is not a verified universal FTMO conversion. Hover over the labels for the actual MT5 lots. When using the native MT5 volume field, distinguish lots from the converted units. The multiplier is never used in the risk or margin calculations.

- Each distance is sized independently using the current account balance, subject to daily safety limits and market conditions.
- A DAX point means a price change of 1.00, not an internal MT5 point.
- The daily safety state persists across restarts and timeframe changes on the same PC. It uses the verified FTMO day starting balance, not a resettable intraday reference.
- The indicator updates reference volumes approximately every second and refreshes on detected account changes.
- If the required data cannot be verified, the labels show `--` or zero volume, as appropriate. Safety diagnostics appear in the Experts log and tooltips.

## Default inputs

| Input | Default |
|---|---|
| Label position | Bottom left |
| Save settings for account login | 0 (load saved profile) |
| Initial account size | 100,000 (account currency) |
| Safety reserve | 0.50% of initial size |
| FTMO phase | Challenge |
| Maximum daily losses | 4 (hard cap 4) |
| Legacy EUR loss threshold | 0.0 (ignored since v1.17) |
| Commission and fees (account currency/lot) | 0.00 |
| Extra adverse execution distance (DAX points) | 0.0 |

The phase input retains the Verification option, but Risk Management Plan v2.0 accepts only the two specific account configurations above.

## Risk model: Risk Management Plan v2.0

| Supported account | Per-entry cap | Personal daily loss limit | Personal daily profit target |
|---|---:|---:|---:|
| 100,000 USD Challenge | 75 USD | 150 USD | 300 USD |
| 10,000 EUR Funded | 5 EUR | 10 EUR | 20 EUR |

The reference risk per entry is the smaller of the account's entry cap and 1.5% of usable risk capital (current balance less the 90% initial-balance equity floor and configured reserve), rounded down to cents. Further caps use the verified midnight balance, personal daily loss limit, 5% initial-balance daily loss allowance, reserve, and current/projected equity. The indicator does not credit unrealized profit to the personal daily allowance.

A completed position counts as a loss if both its price P/L and its net P/L are negative, including manual losing exits but excluding price break-even exits that are negative solely due to fees. This is a loss count, not a maximum number of entries. The default limit is four qualifying losses. The former EUR threshold and planned-trade divisor are not used in v1.20.

A reached personal daily profit target, breached safety floor, qualifying loss cap or reached evaluation target produces zero additional reference volume. A detected equity breach is persisted. An open position with verified stop exposure may still display reference volumes; these are not authorization for an additional entry.

Native indicator-compatible estimates use broker contract size, tick values, currency conversion, spread, observed/configured costs, slippage, volume and margin settings. A minimum 5% execution allowance is included; volume is rounded downward to the sheet's 0.1-lot precision and then to the broker grid. The indicator does not use native trading calculation functions reserved for other MQL5 program types.

## Limitations

This is a read-only sizing aid, not a guarantee of execution, risk or FTMO compliance. Actual stop distance, floating P/L, free margin, conversion rates, fees, slippage and gaps can change the risk. The indicator does not block orders or close positions. Check the actual MT5 volume, exposure and account objectives before relying on the displayed reference. Compilation and live behavior of v1.20 have not been independently verified here; validate on demo before relying on it.

## Version history

- **1.20:** User-defined 10× display conversion to FTMO units; actual MT5 lot volumes retained in tooltips.
- **1.19:** Added a 50-point row and SL wording to all four labels.
- **1.18:** M5 reference lots for 20, 30 and 40 DAX points.
- **1.17:** Risk Management Plan v2.0; live-balance sizing, separate account caps and persistent daily safety state.
- **1.13:** Two black labels only; log-only diagnostics; allow first daily plan initialization during an open trade.
- **1.12:** Corrected signed/unsigned comparison warning.
- **1.11:** Fixed daily M1/M5 volumes, persistent daily plans and Rule B loss counting.
- **1.10:** Allocated remaining daily budget across planned entries.
- **1.08:** Added account-specific saved profiles, USD/EUR support, configurable initial account size and percentage safety reserve.
- **1.07:** Added 15-point row; default slippage allowance changed to 0.0.

## License

MIT. See the [repository license](../../LICENSE).
