# Connect your banks (SimpleFIN Bridge)

FinTrack gets your balances and transactions from [SimpleFIN Bridge](https://bridge.simplefin.org)
($15/year). Access is read-only: neither SimpleFIN nor FinTrack can move money.

1. Sign up at <https://bridge.simplefin.org> and add your banks, cards and brokerages.
2. Create a setup token at <https://bridge.simplefin.org/simplefin/create> and copy it.
3. In FinTrack: **Settings → Add SimpleFIN connection** → paste the token → **Connect**.

After the first sync, your accounts appear with 90 days of history. They're private to you until you
share them on the **Accounts** page.

## Good to know

- **The token works once.** If something goes wrong, create a new one.
- **Syncing:** automatic every 6 hours, and **Sync now** up to 12 times a day. SimpleFIN itself
  updates from your banks about once a day.
- **Adding a bank later:** add it in SimpleFIN, then press **Sync now**. You don't need a new token.
- **A bank shows an error in Settings:** sign in to that bank again in SimpleFIN.
- **Removing a connection:** remove it in FinTrack's Settings, and delete the app connection in SimpleFIN.
- **Trying it without a real bank:** paste a demo token from
  <https://beta-bridge.simplefin.org/info/developers>, or the reusable demo URL
  `https://demo:demo@beta-bridge.simplefin.org/simplefin`.
