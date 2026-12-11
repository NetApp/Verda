# 01 AppVaults

An AppVault points Trident Protect at a bucket (AWS S3, Azure Blob, Google Cloud, ONTAP S3, StorageGRID, generic S3) that holds snapshot metadata and backups. The bucket must exist already. AppVaults live in the `trident-protect` namespace.

`tridentctl-protect create appvault` takes the **name of an existing Secret** (`--secret`), so create the Secret first. `scripts/create-appvault-secret.sh` builds it from environment variables, so keys never appear on a command line or in the chat:

```bash
export S3_ACCESS_KEY_ID=... S3_SECRET_ACCESS_KEY=...        # AWS, ONTAP S3, StorageGRID, generic S3 (S3_SESSION_TOKEN optional)
export AZURE_ACCOUNT_NAME=... AZURE_ACCOUNT_KEY=...         # Azure (the Secret holds accountName and accountKey)
export GCP_CREDENTIALS_FILE=/path/sa.json                   # GCP
export VAULT_PASSWORD=...                                   # optional, see below

cd scripts
./create-appvault-secret.sh --name my-vault-secret --kind s3 --dry-run     # redacted preview
./create-appvault-secret.sh --name my-vault-secret --kind s3
```

Then the vault (use the preview first):

```bash
cd ../../00-prerequisites/scripts
./tp-run.sh -- create appvault AWS my-vault --bucket my-bucket --endpoint s3.eu-central-1.amazonaws.com --secret my-vault-secret
./tp-run.sh --yes -- create appvault AWS my-vault --bucket my-bucket --endpoint s3.eu-central-1.amazonaws.com --secret my-vault-secret
./wait-for.sh --kind appvault --name my-vault
tridentctl-protect get appvault
```

**Endpoint = host only** (`s3.rbx.io.cloud.ovh.net`, not `https://...`); a scheme or path puts the AppVault in Error: "Endpoint url cannot have fully qualified paths". A failed AppVault cannot be fixed by editing flags: delete it and create it again.

| Provider | Command | Notes |
| --- | --- | --- |
| AWS | `create appvault AWS NAME -b BUCKET -e ENDPOINT -s SECRET` | `--iam` instead of keys (no Secret); `--proxy-url`, `--root-ca FILE`, `--skip-cert-validation`, `--no-tls` |
| ONTAP S3, StorageGRID, generic S3 | `create appvault OntapS3\|StorageGridS3\|GenericS3 NAME -b BUCKET -e ENDPOINT -s SECRET` | same TLS and proxy flags |
| Azure | `create appvault Azure NAME -a ACCOUNT -b CONTAINER -e core.windows.net -s SECRET` | Secret keys `accountName` and `accountKey`; the endpoint is the Azure storage domain |
| GCP | `create appvault GCP NAME -b BUCKET -p PROJECT_ID -s SECRET/credentials` | Secret key `credentials` |

Optional: `--prefix PATH` (path inside the bucket; deleting backups failed with a prefix on older releases, ASTRACTL-34164, now fixed: test a backup deletion once on your release), `--vault-password-secret-ref SECRET` (Secret with `VAULT_PASSWORD`; create it with `create-appvault-secret.sh --vault-password-secret SECRET`). **Keep that password**: without it backups cannot be restored after the cluster is lost.

Contents: `tridentctl-protect get appvaultcontent VAULT --app APP --show-resources all --show-paths` (backups and snapshots with their archive paths; `--cluster NAME` (filter by the cluster the backup came from; the flag needs a value), `--desc`, `--show-uuids`). Delete: `tp-run.sh -- delete appvault NAME` (does not delete the Secret or the bucket data; check what still references it first).

For S3 providers the keys can come from an AWS shared credentials profile instead of the environment: `create-appvault-secret.sh --name SECRET --kind s3 --aws-profile PROFILE` (reads `~/.aws/credentials` or `$AWS_SHARED_CREDENTIALS_FILE` locally, never prints the values).
