# OpenClaw Mac to DGX Spark Migration

This repo packages the steps needed to move an existing OpenClaw gateway from a macOS machine onto a DGX Spark over SSH.

It is designed for this model:

- The Mac is the current OpenClaw host.
- The DGX Spark becomes the new primary OpenClaw host.
- The Mac becomes the remote control client after migration.

## What gets moved

- OpenClaw state directory such as `~/.openclaw`
- Optional profile state directories such as `~/.openclaw-work`
- OpenClaw workspace such as `~/.openclaw/workspace`

Do not commit the generated archives. They can contain tokens, channel credentials, auth profiles, and conversation history.

## Folder layout

- `mac/create-openclaw-transfer-bundle.sh`
  Creates a timestamped archive of state and workspace on the Mac.
- `mac/copy-bundle-to-spark.sh`
  Copies the generated bundle to the Spark over SSH/SCP.
- `spark/restore-openclaw-on-spark.sh`
  Restores the bundle on the Spark, applies OpenClaw doctor, and prints next steps.

## Assumptions

- SSH access from the Mac to the Spark works.
- The Spark already has OpenClaw installed.
- You know the OpenClaw state dir and workspace path on the Mac.
- You want the Spark to own the gateway after migration.

## Quick flow

On the Mac:

```bash
chmod +x mac/create-openclaw-transfer-bundle.sh mac/copy-bundle-to-spark.sh
./mac/create-openclaw-transfer-bundle.sh
./mac/copy-bundle-to-spark.sh
```

Then SSH from the Mac into the Spark:

```bash
ssh <spark-user>@<spark-host>
```

Yes, once SSH is working from the Mac to the Spark, you can log into the Spark directly and complete the restore from there.

On the Spark:

```bash
chmod +x ../restore-openclaw-on-spark.sh
../restore-openclaw-on-spark.sh
```

## Recommended migration order

1. Stop the OpenClaw gateway on the Mac before bundling.
2. Create the transfer bundle on the Mac.
3. Copy the bundle to the Spark over SCP.
4. SSH into the Spark and restore the bundle there.
5. Run `openclaw doctor`.
6. Start the gateway on the Spark.
7. Repoint the macOS app to the Spark using Remote over SSH.

## Safety notes

- Treat the bundle like a secrets archive.
- Prefer a private repo only for the scripts and docs, never for the generated bundle.
- Verify file ownership on the Spark matches the user that will run the gateway.
- If your current setup uses a non-default profile or custom `OPENCLAW_STATE_DIR`, set those explicitly when you run the scripts.

## Example

Bundle with a custom profile and workspace:

```bash
OPENCLAW_STATE_DIR="$HOME/.openclaw-work" \
OPENCLAW_WORKSPACE_DIR="$HOME/.openclaw/workspace-work" \
./mac/create-openclaw-transfer-bundle.sh
```

Copy to a specific host and folder:

```bash
SPARK_HOST=spark-ce3d.local \
SPARK_USER=mxrcmunoz \
REMOTE_DIR=/home/mxrcmunoz/migrations \
./mac/copy-bundle-to-spark.sh
```
