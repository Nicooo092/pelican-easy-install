<div align="center">

# pelican-easy-install

**A one-command installer for [Pelican Panel](https://pelican.dev) and its Wings daemon.**

Built in the spirit of [pterodactyl-installer](https://github.com/pterodactyl-installer/pterodactyl-installer), rewritten from scratch for Pelican.

[![License: MIT](https://img.shields.io/github/license/Nicooo092/pelican-easy-install?color=blue)](LICENSE)
[![GitHub stars](https://img.shields.io/github/stars/Nicooo092/pelican-easy-install?style=social)](https://github.com/Nicooo092/pelican-easy-install/stargazers)
[![Last commit](https://img.shields.io/github/last-commit/Nicooo092/pelican-easy-install)](https://github.com/Nicooo092/pelican-easy-install/commits/main)
[![Shell](https://img.shields.io/badge/shell-bash-1f425f.svg)](install.sh)

*Unofficial, community script — not affiliated with the Pelican Project.*

</div>

---

If this saved you the trouble of setting up Pelican by hand, consider **starring the repo** — it's the easiest way to help other people find it.

---

## Quick start

Run as root on a fresh server:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/Nicooo092/pelican-easy-install/main/install.sh)
```

You'll get a menu to install the Panel, Wings, or both on the same machine.

## Table of contents

- [Supported operating systems](#supported-operating-systems)
- [What this script automates](#what-this-script-automates)
- [What this script does not automate (and why)](#what-this-script-does-not-automate-and-why)
- [Local testing (for contributors)](#local-testing-for-contributors)
- [Credits](#credits)
- [License](#license)

## Supported operating systems

| OS | Versions |
|---|---|
| Ubuntu | 22.04, 24.04 |
| Debian | 11, 12 |

Anything else is rejected up front with a clear error rather than limping along untested.

## What this script automates

**Panel** — nginx, MariaDB, Redis, PHP 8.3, Composer, downloading and configuring the
panel, database + admin account creation, the queue worker, the scheduler cron job,
and (optionally) a Let's Encrypt certificate via certbot.

**Wings** — Docker, downloading the Wings binary, the systemd service, and (optionally)
a Let's Encrypt certificate for a dedicated Wings domain — separate from the panel's,
terminated by Wings itself rather than proxied through nginx.

Wings is configured automatically using `wings configure --panel-url ... --token ...
--node ...`, which pulls its config directly from the Panel's API. You only need to
supply the panel URL, an Application API token, and a node ID.

## What this script does not automate (and why)

- **If you choose "Both"** (Panel + Wings on the same machine), the Node is created
  for you automatically via `php artisan p:node:make` right after the Panel install —
  no manual step needed for that part.
- **If Wings runs on a separate machine** from the Panel, the Node has to be created
  once through the Panel's web UI instead (`Admin -> Nodes -> Create New`), since this
  script has no shell access to the Panel box to run `p:node:make` from there, and
  creating a Node remotely via the Application API isn't implemented — the request
  body for `POST /api/application/nodes` isn't documented anywhere that doesn't
  require an already-authenticated Panel session, so it isn't something this script
  guesses at.
- **An Application API key is always manual**, via the Panel's web UI
  (`Admin -> your account -> API Credentials`) — current Pelican Panel has no
  command-line or API way to create one. Every other Pelican installer script has
  this same limitation; it's not something missing from this project, it's a current
  gap in the Panel itself.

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

---

<div align="center">

Questions or issues? [Open one here](https://github.com/Nicooo092/pelican-easy-install/issues).
And if it worked for you, that star really does help.

</div>
