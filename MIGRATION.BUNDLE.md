# MIGRATION.BUNDLE

This is the exact runbook for moving an existing macOS OpenClaw setup onto the DGX Spark.

## Spark-side facts

- Spark hostname: `spark-ce3d`
- Spark LAN IP: `192.168.1.139`
- Spark SSH user: `mxrcmunoz`
- Spark OpenClaw home: `/home/mxrcmunoz/Desktop/openclaw-home`
- Spark OpenClaw launcher: `/home/mxrcmunoz/Desktop/bin/openclaw`
- Spark LAN gateway launcher: `/home/mxrcmunoz/Desktop/bin/ocgw-lan`
- Spark migration repo: `https://github.com/marcmunoz-uno/openclaw-spark-migration`

## Goal

- Mac current state is the source of truth.
- Spark becomes the primary OpenClaw host.
- Mac becomes the remote operator and optional node.

## Before migration

On the Spark:

```bash
cd ~/Desktop
cp -a openclaw-home openclaw-home.pre-migration
```

This preserves the current Spark setup as a rollback point.

If you want the Spark gateway reachable from the Mac over LAN:

```bash
/home/mxrcmunoz/Desktop/bin/ocgw-lan
```

Mac-side gateway connection settings:

```text
URL: ws://192.168.1.139:18789
Token: read from ~/Desktop/openclaw-home/.openclaw/openclaw.json on the Spark
```

For this Spark, use the custom OpenClaw home explicitly during restore:

```bash
export OPENCLAW_HOME="/home/mxrcmunoz/Desktop/openclaw-home"
export OPENCLAW_STATE_TARGET="/home/mxrcmunoz/Desktop/openclaw-home/.openclaw"
export OPENCLAW_WORKSPACE_TARGET="/home/mxrcmunoz/Desktop/openclaw-home/.openclaw/workspace"
```

## Preferred migration path

Use SSH for the actual transfer.

From the Mac:

```bash
ssh mxrcmunoz@192.168.1.139
```

If that works cleanly, use the repo scripts on the Mac:

```bash
chmod +x mac/*.sh
./mac/preflight-openclaw-migration.sh
./mac/stop-openclaw-on-mac.sh
./mac/create-openclaw-transfer-bundle.sh
SPARK_HOST=192.168.1.139 SPARK_USER=mxrcmunoz ./mac/copy-bundle-to-spark.sh
```

Then SSH into the Spark and restore:

```bash
ssh mxrcmunoz@192.168.1.139
cd ~/openclaw-migration
tar -xzf openclaw-transfer-*.tgz
cd openclaw-transfer-*
bash ../restore-openclaw-on-spark.sh
bash ../verify-openclaw-on-spark.sh
```

## After restore

Start the Spark gateway:

```bash
/home/mxrcmunoz/Desktop/bin/openclaw gateway
```

Or, if you want temporary LAN access for Mac-side coordination:

```bash
/home/mxrcmunoz/Desktop/bin/ocgw-lan
```

Then reconnect from the Mac.

## High-risk items to check before import

- macOS-only tools or automations in your swarm
- absolute `/Users/...` paths inside prompts, skills, scripts, or repos
- local browser/app integrations that only exist on the Mac
- channel configs that still point at the Mac instead of the Spark
- stale auth profiles for providers you no longer want to use

## Rollback

If the migration is bad, stop OpenClaw on the Spark and restore the pre-migration backup:

```bash
cd ~/Desktop
mv openclaw-home openclaw-home.failed-migration.$(date +%Y%m%d-%H%M%S)
cp -a openclaw-home.pre-migration openclaw-home
```
