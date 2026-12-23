# Hosted Trippy

A web service that fixes GitHub issues. Someone connects GitHub, picks projects and sets a monthly limit. Trippy writes the fixes, tests them and opens pull requests. A fix costs $5 if it is merged and stays in for 14 days. Everything else is free.

How it is built and the rules it keeps: [DESIGN.md](DESIGN.md).

## Try it

You need [Node](https://nodejs.org) 22.13 or newer, and git 2.40 or newer.

```sh
cd service
npm install
npm run demo
```

Open the address it prints. You sign in to a pretend GitHub that runs on your own computer, with a sample project and eight real mistakes in it. Turn the project on, set a limit, press Fix, merge, look at Money, take it back. No account, no key, no money.

The demo knows its answers by heart. To let Claude write them: `ANTHROPIC_API_KEY=... DEMO_ENGINE=real npm run demo`. That needs Docker and costs real money for each fix.

Tests: `npm test`. The ones for the box are skipped without Docker.

## Set it up for real

You need a Linux machine that is always on, a web address such as `trippy.example.com` that points to it, and an hour.

**1. The machine.** Install Node, git, [Docker](https://docs.docker.com/engine/install/) and [gVisor](https://gvisor.dev/docs/user_guide/install/). gVisor is the wall around code from strangers, and Trippy does not start a worker without it. Check it: `docker run --rm --runtime=runsc hello-world`. Then get this folder onto the machine and run `npm ci --omit=dev --ignore-scripts` in it.

**2. The address.** Something has to take https and pass it on to port 8080. With [Caddy](https://caddyserver.com) that is one file, `/etc/caddy/Caddyfile`:

```
trippy.example.com {
  reverse_proxy localhost:8080 {
    flush_interval -1
  }
}
```

**3. The GitHub App.** On GitHub: Settings, Developer settings, GitHub Apps, New GitHub App.

- Homepage URL: `https://trippy.example.com`
- Callback URL: `https://trippy.example.com/auth/github/callback`. Leave "Expire user authorization tokens" on and "Request user authorization during installation" off
- Setup URL: `https://trippy.example.com/app`, and tick "Redirect on update"
- Webhook URL: `https://trippy.example.com/hooks/github`. Secret: the output of `openssl rand -hex 32`. Keep it for step 5
- Repository permissions: Contents, Pull requests and Actions **read and write**. Issues, Checks and Commit statuses **read**. Nothing else. Actions is for starting a project's checks a second time before an auto-merge
- Subscribe to events: Issues, Issue comment, Pull request, Push, Check suite, Workflow run
- Where can it be installed: "Any account" once you want customers

Then, on the App's page, write down the App ID and the Client ID, press "Generate a new client secret", and press "Generate a private key", which downloads a `.pem` file.

**4. Stripe.** Stay in test mode. Developers, API keys: copy the secret key, which starts with `sk_test_`. Developers, Webhooks: add `https://trippy.example.com/hooks/stripe` with the events `checkout.session.completed`, `invoice.paid`, `invoice.payment_failed`, `payment_method.detached` and `customer.deleted`, and copy its signing secret, which starts with `whsec_`. Without Stripe everything works except cards and bills.

**5. The settings.** Put them in `/etc/trippy.env` and make it yours alone with `chmod 600 /etc/trippy.env`:

```
NODE_ENV=production
PUBLIC_URL=https://trippy.example.com
DATA_DIR=/var/lib/trippy
TRUST_PROXY=yes
SESSION_SECRET=      another openssl rand -hex 32
GITHUB_APP_ID=
GITHUB_APP_SLUG=     the last part of github.com/apps/...
GITHUB_CLIENT_ID=
GITHUB_CLIENT_SECRET=
GITHUB_PRIVATE_KEY=  the output of: base64 -w0 your-file.pem
GITHUB_WEBHOOK_SECRET=
STRIPE_SECRET_KEY=
STRIPE_WEBHOOK_SECRET=
ANTHROPIC_API_KEY=   from console.anthropic.com
BOX_RUNTIME=runsc
```

Leave out the explanations: everything after `=` counts. If a setting is missing or unsafe, Trippy says which one and does not start.

**6. Start it.** Two programs, both with those settings: `npm start` is the website and the clock, `npm run worker` writes the fixes. To keep them running, make `/etc/systemd/system/trippy.service`:

```
[Service]
WorkingDirectory=/opt/trippy/service
EnvironmentFile=/etc/trippy.env
ExecStart=/usr/bin/npm start
Restart=always
[Install]
WantedBy=multi-user.target
```

Copy it to `trippy-worker.service` with `ExecStart=/usr/bin/npm run worker`, then `systemctl enable --now trippy trippy-worker`. More workers on the same machine: start more copies.

**7. Check it.** Open your address, sign in, install the App on a project of your own, set a limit and fix one small issue. On the App's page, Advanced, every webhook delivery should be green. Pay with Stripe's test card 4242 4242 4242 4242.

## Good to know

- **Real money.** A live Stripe key is refused until you also set `TRIPPY_LIVE=yes`. Before that: terms, a privacy page and whatever tax your country asks for. None of that is in here
- **Backup.** Everything is in `DATA_DIR/trippy.db`. Copy it with `sqlite3 trippy.db ".backup copy.db"`, not with `cp`
- **Changing `SESSION_SECRET`** signs everyone out and does nothing worse
- **Your own costs.** One fix may use `JOB_MAX_USD` (4) and `JOB_MAX_MINUTES` (40). What a team can use without paying: `FREE_OPEN` (3), `NO_CARD_FIXES` (3), `FREE_COST_USD` (10)
- **One machine.** The website and all workers share one file, so they have to be on the same machine
