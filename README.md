# Shipyard

Docker Compose setup for a single Raspberry Pi 5 running an ADS-B flight tracking
station. It feeds FlightRadar24, FlightAware, AirNav Radar, Plane Finder and
several community aggregators, and serves a local map and system graphs.

Built on the excellent images from [sdr-enthusiasts](https://github.com/sdr-enthusiasts).

> No Docker Swarm — this is a plain `docker compose` deployment on one host.

## 🗂️ Services

All services live in a single stack: [flight-tracking/docker-compose.yml](flight-tracking/docker-compose.yml).

| Service | Image | Purpose |
| --- | --- | --- |
| `ultrafeeder` | `sdr-enthusiasts/docker-adsb-ultrafeeder` | ADS-B decoder, aggregator feeder, TAR1090 map, graphs1090 |
| `fr24` | `sdr-enthusiasts/docker-flightradar24` | FlightRadar24 feeder |
| `piaware` | `sdr-enthusiasts/docker-piaware` | FlightAware feeder |
| `airnavradar` | `sdr-enthusiasts/docker-airnavradar` | AirNav Radar (ex-RadarBox) feeder |
| `planefinder` | `sdr-enthusiasts/docker-planefinder` | Plane Finder feeder |
| `planefence` | `sdr-enthusiasts/docker-planefence` | Web page listing aircraft that pass nearby |

### Ports

| Port | Service |
| --- | --- |
| `8080` | Ultrafeeder web interface (TAR1090 map, graphs1090) |
| `8754` | FlightRadar24 feeder status |
| `30053` | Plane Finder web UI |
| `8088` | Planefence web page |

Only `ultrafeeder` touches the SDR. Every other feeder pulls from it over Beast,
so one dongle serves all of them. Each feeder has its own Docker network with
only `ultrafeeder` in it, so the feeders cannot reach each other.

### Who gets fed how

Ultrafeeder feeds these **natively**, from one `ULTRAFEEDER_CONFIG` block — no
container each: adsb.fi, adsb.lol, airplanes.live, Planespotters, TheAirTraffic,
AVDelphi, FlyItalyADSB, ADSB Exchange.

The rest run their own container because they ship a closed feeder binary:
FlightRadar24, FlightAware, AirNav Radar, Plane Finder.

Adding another native aggregator is one line in `ULTRAFEEDER_CONFIG`. Note that
ADS-B feeding is nearly free, but each `mlat,` line is a separate sync process —
CPU climbs with the MLAT count, not the ADS-B count.

### Why FlightRadar24 has MLAT disabled

`fr24` is set to `MLAT=no`, which is what FR24 asks for when you feed other
networks. Two reasons it is the right call here:

1. **Timing.** FR24's MLAT wants a direct, unmodified feed from the SDR for
   accurate timestamps. In this stack `fr24` reads a relayed Beast stream from
   `ultrafeeder`, so its MLAT solution would be degraded anyway.
2. **Feedback loop.** `READSB_FORWARD_MLAT_SBS=true` and the mlathub mean
   MLAT-derived positions from other networks are merged into ultrafeeder's
   output. If FR24 ran MLAT over that stream it would treat synthetic positions
   as real receptions and poison its own solver.

`no` is already the container's default; it is set explicitly so the intent is
obvious. There is no `MLAT-without-gps` variable in this container — that line
in FR24's docs refers to their own `fr24feed.ini` on a bare-metal install.

## 🔌 Hardware

- Raspberry Pi 5
- RTL-SDR USB dongle + 1090 MHz antenna

Install the udev rules so the dongle is accessible without root:

```bash
sudo install -o root -g root -m 0644 flight-tracking/60-rtl-sdr.rules /etc/udev/rules.d/60-rtl-sdr.rules
sudo udevadm control --reload-rules && sudo udevadm trigger
```

## ⚙️ Configuration

[flight-tracking/temp.env](flight-tracking/temp.env) is the template, committed
with every key blank. On the Pi:

```bash
cd ~/git/shipyard/flight-tracking && install -m 600 temp.env .env
```

Then fill it in. `.env` is git-ignored; `temp.env` is not, so never put real
keys in the template.

Two of the values are generated rather than looked up:

```bash
# MULTIFEEDER_UUID and ADSBX_UUID - run once each, paste into .env
cat /proc/sys/kernel/random/uuid
```

Where the keys come from:

| Key | Source |
| --- | --- |
| `FR24_SHARING_KEY` | https://www.flightradar24.com/share-your-data |
| `FLIGHTAWARE_FEEDER_ID` | https://flightaware.com/adsb/piaware/ |
| `PLANEFINDER_SHARECODE` | https://planefinder.net/sharing/create-sharecode |
| `AIRNAV_SHARING_KEY` | generated on first run — see below |

AirNav Radar has no signup page for the key. Leave it blank, start the stack,
and read the key the container generates on its first run:

```bash
docker compose logs airnavradar | grep -i key
```

Paste it into `.env` and `docker compose up -d airnavradar` again.

### Planefence

[flight-tracking/planefence.config](flight-tracking/planefence.config) sets the
radius, altitude and units. The location comes from `.env`. After a change:

```bash
docker compose up -d --force-recreate planefence
```

History is kept in memory only, so recreating the container clears it.

## 🚀 Running

```bash
cd flight-tracking
docker compose pull
docker compose up -d
```

Ultrafeeder persists data to `/opt/adsb/ultrafeeder/` on the host. The
containers create these directories on first run; to pre-create them:

```bash
sudo mkdir -p /opt/adsb/ultrafeeder/globe_history /opt/adsb/ultrafeeder/graphs1090
```

Then open the map at `http://<pi-address>:8080`.

## 🤖 Remote setup

[setup_remote.sh](setup_remote.sh) provisions the Pi from scratch: it clones this
repo to `~/git/shipyard`, installs `~/update_shipyard.sh` for manual reviewed
updates (removing any old unattended cronjob), and runs the first deployment.

Download, inspect, and run it **on the Pi**:

```bash
curl -fsSLO https://raw.githubusercontent.com/TheQuietBlock/shipyard/main/setup_remote.sh
less setup_remote.sh
bash setup_remote.sh
```

The script will not overwrite an existing `flight-tracking/.env` — copy yours
into place before or after the first run.

## 📂 Layout

```
.
├── flight-tracking/
│   ├── docker-compose.yml     # The whole stack
│   ├── planefence.config      # Planefence settings (no location in here)
│   ├── 60-rtl-sdr.rules       # RTL-SDR udev rules
│   ├── update-pins.sh         # Re-pin images to newest digests
│   ├── temp.env               # Config template (committed, keys blank)
│   └── .env                   # Your config (git-ignored, cp from temp.env)
├── setup_remote.sh            # Pi provisioning + manual update script
└── README.md
```

## 🛠️ Troubleshooting

```bash
cd flight-tracking
docker compose ps
docker compose logs -f ultrafeeder
docker compose logs -f fr24
docker compose logs -f piaware
```

- **RTL-SDR not detected** — check `lsusb`, confirm the udev rules are installed,
  and make sure no host process (e.g. `dump1090`) is holding the dongle.
- **No aircraft on the map** — verify the antenna connection and that
  `FEEDER_LAT`/`FEEDER_LONG` are set; an unset location breaks MLAT.
- **Empty environment variables** — Compose reads `.env` from the directory you
  run it in, so run `docker compose` from inside `flight-tracking/`.
- **Updating** — review changes, then run `~/update_shipyard.sh` on the Pi (no cronjob; updates are manual).

## 💾 microSD wear

This host boots from a microSD card, so the stack is tuned to write as little
as possible:

- **Capped container logs.** Every service uses a shared `x-logging` anchor —
  `json-file`, 5 MB × 2 files. Docker's default is *unbounded*, and a chatty
  container filling `/var/lib/docker` is the fastest way to kill a card.
- **`LOGLEVEL=error`** on ultrafeeder, `DEBUG_LEVEL=0` on airnavradar,
  `VERBOSE_LOGGING=false` on fr24.
- **`tmpfs` for `/var/log`** on every feeder, so in-container logs never touch
  the card at all.
- **`GRAPHS1090_REDUCE_IO=true`** keeps the graphs1090 RRD data in `/run`
  (tmpfs) and flushes one archive (about 8 MB) to disk every 6 hours.
- **`READSB_WRITE_STATE_ONLY_ON_EXIT=true`** keeps readsb from writing its
  state to disk continuously.
- **`MAX_GLOBE_HISTORY=7`** limits history retention to 7 days.

Two writers are deliberately left alone, because disabling them costs you real
features:

- `graphs1090` flushes to `/opt/adsb/ultrafeeder/graphs1090` every 6 hours,
  about 32 MB per day. A crash or power cut loses at most the last 6 hours of
  graphs.
- `globe_history` gets one small heatmap file every 30 minutes, well under
  1 MB per day. `READSB_ENABLE_HEATMAP=false` would stop it, at the cost of the
  heatmap and replay features on the map.

Measured in December 2026, the host OS (apt caches, ClamAV updates, journald)
writes more than the containers do. Moving only `/opt/adsb` to an SSD therefore
saves little; moving the whole OS to an SSD is the real fix.

## 🔒 Security

Upstream ships no hardening keys, so what is here is this repo's own:

- `no-new-privileges:true` and capped `json-file` logging (5m × 2) on all services.
- `cap_drop: [ALL]` everywhere. The s6-based feeders add back only `CHOWN`,
  `DAC_OVERRIDE`, `FOWNER`, `SETUID`, `SETGID` and `KILL`.
- `mem_limit` and `pids_limit` on every service (tmpfs mounts count against
  the memory limit, so ultrafeeder gets 1g).
- `read_only` is deliberately not set: every feeder writes its config into
  `/etc` at start-up and fails on a read-only root filesystem.
- The feeder images ship their own `HEALTHCHECK`.
- No container mounts the Docker socket.
- Each feeder is on its own network, shared only with `ultrafeeder`. Blocking
  containers from the LAN is done in the host firewall (`DOCKER-USER`).
- There is no watchtower: images are digest-pinned and updated by hand with
  `update-pins.sh`, so an always-on container holding the Docker socket added
  risk for no benefit. `UPDATE_TAR1090=false` keeps ultrafeeder from
  self-updating its web UI.
- `setup_remote.sh` sets `umask 077`, enforces `chmod 600` on `.env`, and no
  longer installs an unattended daily `git pull` cronjob.
- `/proc/diskstats` is mounted read-only.
- No reverse proxy or TLS termination in this repo — everything is LAN-only.

- Every image is pinned by digest (`repo:tag@sha256:...`), so
  `docker compose pull` never deploys an unreviewed image. The feeder images
  publish no version tags, so a digest is the only reliable pin.

### Applying security updates

```bash
cd ~/git/shipyard/flight-tracking
./update-pins.sh          # re-resolve each tag to its newest digest
git diff                  # review what changed
git switch -c chore/bump-image-digests
git commit -am "chore: bump image digests" && git push -u origin HEAD
# open a PR titled "[PAT] Bump image digests", merge it, then:
git switch main && git pull --ff-only && git fetch --prune
~/update_shipyard.sh      # deploy
```

Nothing checks for updates automatically — run `update-pins.sh` periodically.

## 📚 Resources

- [docker-adsb-ultrafeeder](https://github.com/sdr-enthusiasts/docker-adsb-ultrafeeder)
