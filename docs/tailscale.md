# Use FinTrack from your phone (Tailscale)

This gives FinTrack a private HTTPS address, `https://fintrack.<your-tailnet>.ts.net`, that only your
own devices can open. Tailscale is free for personal use.

1. Install [Tailscale](https://tailscale.com/download) on this computer and on your phone, signed in to
   the same account. On a Mac, also choose Tailscale menu bar icon → **Settings → Install CLI**.
2. In the [admin console](https://login.tailscale.com/admin):
   - **DNS** → turn on **HTTPS Certificates**.
   - **Machines** → this computer → **⋯** → **Edit machine name**: `fintrack`. Then **⋯** →
     **Disable key expiry**.
3. In the `FinTrack` folder:

   ```bash
   tailscale serve --bg 3000
   echo "COOKIE_SECURE=true" >> backend/.env
   docker compose up -d
   ```

   (On Linux, use `sudo tailscale serve --bg 3000`.)
4. Open `https://fintrack.<your-tailnet>.ts.net` on your phone.

## Tips

- **Keep the computer on.** FinTrack goes offline when the computer sleeps. On a Mac:
  `sudo pmset -a sleep 0 autorestart 1`, and have Docker start at login.
- **Once everyone has signed up:** add `ALLOW_SIGNUP=false` to `backend/.env`, then run
  `docker compose up -d`.
- **Giving your partner access:** invite them to your tailnet (admin console → **Users**).
- **Not working?** `tailscale serve status` and `docker compose ps` show which part is down.
