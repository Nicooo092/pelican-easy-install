# pelican-easy-install

A one-command installer for [Pelican Panel](https://pelican.dev) and its Wings daemon,
in the spirit of [pterodactyl-installer](https://github.com/pterodactyl-installer/pterodactyl-installer)
but built specifically for Pelican.

This is an **unofficial, community script** — not affiliated with the Pelican Project.

## Quick start

Run as root on a fresh server:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/Nicooo092/pelican-easy-install/main/install.sh)
```

You'll get a menu to install the Panel, Wings, or both on the same machine.

## Supported operating systems

- Ubuntu 22.04
- Ubuntu 24.04
- Debian 11
- Debian 12

Anything else is rejected up front with a clear error rather than limping along untested.

## What this script automates

**Panel:** nginx, MariaDB, Redis, PHP 8.3, Composer, downloading and configuring the
panel, database + admin account creation, the queue worker, the scheduler cron job,
and (optionally) a Let's Encrypt certificate via certbot.

**Wings:** Docker, downloading the Wings binary, the systemd service, and (optionally)
a Let's Encrypt certificate for a dedicated Wings domain — separate from the panel's,
terminated by Wings itself rather than proxied through nginx.

Wings is configured automatically using `wings configure --panel-url ... --token ...
--node ...`, which pulls its config directly from the Panel's API. You only need to
supply the panel URL, an Application API token, and a node ID.

## What this script does **not** automate (and why)

Current Pelican Panel has no command-line or API way to create a **Location** — this
has to be done once through the Panel's web UI (`Admin -> Locations -> Create New`).
Every other Pelican installer script has this same limitation; it's not something
missing from this project, it's a current gap in the Panel itself.

Because of that:
- **Location creation is always manual**, via the Panel UI.
- **Node creation is manual by default** (`Admin -> Nodes -> Create New`), via the
  Panel UI. If you choose "Both" (Panel + Wings on the same machine), the installer
  will optionally offer to create the Node for you via `php artisan p:node:make` —
  you'll still need to have created the Location first.
- Creating a Node on a *separate, remote* machine via the Application API instead of
  the UI is not implemented — the request body for `POST /api/application/nodes` isn't
  documented anywhere that doesn't require an already-authenticated Panel session, so
  it isn't something this script guesses at.

Also out of scope for now: Apache, PostgreSQL, SQLite, and any OS outside the list
above. An uninstaller/updater isn't provided either.

## Local testing (for contributors)

If you've cloned this repo directly onto a server instead of using the curl one-liner,
run it against your local copy instead of fetching from GitHub:

```bash
git clone https://github.com/Nicooo092/pelican-easy-install.git
cd pelican-easy-install
PELICAN_INSTALLER_LOCAL=1 bash install.sh
```

## Credits

- [Pelican Panel](https://pelican.dev) — the panel this installs.
- [pterodactyl-installer](https://github.com/pterodactyl-installer/pterodactyl-installer) —
  the installer that inspired this project's shape and UX.

## License

MIT — see [LICENSE](LICENSE).
