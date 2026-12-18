# infra

AWS hosting for this Nuxt site, created and deployed by `.github/workflows/deploy.yml`. Pushing to a deploy branch builds the site, creates or updates the infrastructure, and publishes it.

```
visitor ─► CloudFront ─► CloudFront Function ─► private S3 bucket
           HTTPS, HTTP/3,   301 redirects,         versioned, encrypted,
           security headers /about → /about/index.html  readable only by CloudFront
```

## What gets created (per environment)

| Resource | Default name | Set your own with |
|---|---|---|
| S3 bucket (private, encrypted, versioned, old files kept 30 days) | | `S3_BUCKET_NAME` (required) |
| CloudFront Function (redirects, `index.html` rewrites) | `nuxt-<project>-<env>-viewer-request` | `RESOURCE_NAME` → `<name>-viewer-request` |
| CloudFront Origin Access Control | `nuxt-<project>-<env>-oac` | `RESOURCE_NAME` → `<name>-oac` |
| CloudFront distribution (AWS assigns its ID) | `Name` tag `nuxt-<project>-<env>` | Description: `CF_DESCRIPTION` (required). `Name` tag: `RESOURCE_NAME` |
| Bucket policy (only this distribution can read; HTTPS only) | | |

`<project>` is the GitHub variable `PROJECT_NAME`, or else the repository name. Terraform state is stored at `<project>/<env>/terraform.tfstate` in the account's state bucket. That state is how re-running the pipeline updates resources instead of creating them again.

### Naming each environment

Set the names as variables on each **GitHub environment** (Settings → Environments → `nonprod` / `nonprod-qa` / `main` → Environment variables), before that environment's first deploy. `S3_BUCKET_NAME` and `CF_DESCRIPTION` are required; `RESOURCE_NAME` is optional.

| Environment | `S3_BUCKET_NAME` | `CF_DESCRIPTION` | `RESOURCE_NAME` |
|---|---|---|---|
| `nonprod` | `mysite-nonprod-assets` | `My site - nonprod` | `nuxt-mysite-nonprod` |
| `nonprod-qa` | `mysite-nonprod-qa-assets` | `My site - nonprod-qa` | `nuxt-mysite-qa` |
| `main` | `mysite-prod-assets` | `My site - production` | `nuxt-mysite-prod` |

The environments appear in GitHub after their first deploy. You can also create them yourself first with **New environment**, using the exact names `nonprod`, `nonprod-qa` and `main`.

Rules:
- **Bucket names** are global across *all* AWS accounts: 3–63 characters, lowercase letters, digits, `.` and `-`. If someone else already owns a name, the deploy stops and asks for another one.
- **`RESOURCE_NAME`**: 3–48 characters, letters, digits, `-` and `_`.
- **Renaming an existing environment** means new resources. Terraform's `prevent_destroy` stops the run before anything changes. To rename, follow "Removing an environment" below, then deploy again with the new names.

## Branches and environments

| Event | Result |
|---|---|
| Pull request | Builds the site and checks the Terraform. No AWS access |
| Push to `nonprod` | Deploys **nonprod** |
| Push to `nonprod-qa` | Deploys **nonprod-qa** |
| Push to `main` | Deploys **main** (production) |
| Actions → deploy → Run workflow | Deploys the environment you pick |

GitHub creates each environment the first time it's deployed. To require approval before production deploys, add reviewers under Settings → Environments → main.

To change which branch deploys where, edit the `case` in the `resolve` job of `deploy.yml`, and the `branches:` list at the top.

## GitHub variables

**Required.** The deploy checks these first. If one is missing or malformed, it stops before building and says which one and where to set it.

| Variable | Level | Example | Checked |
|---|---|---|---|
| `AWS_OIDC_ROLE_ARN` | org or repo | `arn:aws:iam::111111111111:role/github-oidc-static-web-deploy-role` | Is an IAM role ARN; the account ID is taken from it |
| `AWS_REGION` | org or repo | `us-east-1` | Looks like a region code |
| `TF_STATE_BUCKET` | org or repo | `client-terraform-state` | Valid bucket name, not the same as `S3_BUCKET_NAME`, then exists and is accessible |
| `S3_BUCKET_NAME` | each environment | `mysite-prod-assets` | Valid bucket name, then (before creating) not taken |
| `CF_DESCRIPTION` | each environment | `My site - production` | 1–128 characters, then (before creating) not used by another distribution |

`CF_DISCRIPTION` is accepted as a misspelling of `CF_DESCRIPTION`. If `AWS_ACCOUNT_ID` is also set, it must match the role ARN.

**Terraform state.** `TF_STATE_BUCKET` is a private, versioned bucket created by the AWS account owner. Every project and environment uses its own file in it, `<project>/<env>/terraform.tfstate`. If it is in another region, also set `TF_STATE_REGION`. Never use the site bucket for state: everything in it is public through CloudFront.

**Optional, per repository or per environment.** Environment-level values override repository-level ones, and those override organization-level ones.

| Variable | Example | Effect |
|---|---|---|
| `PROJECT_NAME` | `shop` | Default resource names and the state path (default: the repo name) |
| `RESOURCE_NAME` | `mysite-prod` | Base name for this environment's CloudFront function and access control |
| `TF_STATE_REGION` | `eu-west-1` | Region of the state bucket (default: `AWS_REGION`) |
| `SPA_MODE` | `true` | For `ssr: false` apps |
| `REDIRECTS` | `{"/old":"/new"}` | 301 redirects. The query string is dropped |
| `PRICE_CLASS` | `PriceClass_All` | Edge locations (default: North America and Europe). Applied at creation only |
| `WEB_ACL_ID` | `arn:aws:wafv2:us-east-1:…` | Attach a WAF. Applied at creation only |
| `NODE_VERSION` | `22` | Default: `.nvmrc` / `.node-version`, else 22 |
| `BUILD_COMMAND` | `pnpm run generate` | Default: the `generate` script, else `npx nuxi generate` |
| `NUXT_*` (variables or secrets) | `NUXT_PUBLIC_API_BASE` | Passed to the build |
| `TF_VAR_*` | `TF_VAR_noncurrent_version_expiration_days=90` | Any other Terraform input |

## Custom domains

The pipeline doesn't create certificates or DNS records. Each site gets a `https://<id>.cloudfront.net` address. To use your own domain, raise a request with the AWS account owner, and give them this environment's distribution ID and CloudFront address (`distribution_id` and `distribution_domain_name` in the deploy log). They will:
1. Issue an ACM certificate for the domain in **us-east-1**.
2. Add the domain and certificate to the distribution (CloudFront console → the distribution → Settings → Edit).
3. Point the domain's DNS (CNAME or alias) at the CloudFront address.

Deploys leave the distribution's domains and certificate alone, so these settings stay. The deploy summary keeps showing the `cloudfront.net` address.

Settings can also go in `infra/env/<env>.tfvars` if you prefer them in code review. A tfvars file wins over GitHub variables.

## CloudFront pricing plans

You can put a distribution on a CloudFront flat-rate pricing plan (including the Free plan) from the CloudFront console. The plan attaches its own WAF web ACL and sets the price class. The pipeline leaves both alone after creation, so deploys keep working on a distribution with a plan.

## AWS access the deploy role needs

The AWS account owner (for example a client) creates the role and the state bucket **once**. The role works with patterns, not project names, so new projects need nothing more from the owner. Send them two files, with the placeholders filled in:

| Placeholder | Meaning | Example |
|---|---|---|
| `ACCOUNT_ID` | AWS account ID | `111111111111` |
| `GITHUB_OWNER` | GitHub user or organization whose repos may deploy | `my-org` |
| `GITHUB_OWNER_ID` | Its numeric ID: `https://api.github.com/users/<owner>` → `id` | `90062689` |
| `STATE_BUCKET` | Terraform state bucket (`TF_STATE_BUCKET`) | `nuxt-tfstate-111111111111` |
| `NAME_PREFIX` | Every CloudFront function name must start with `<prefix>-` | `nuxt` |

With `NAME_PREFIX` = `nuxt`, the default CloudFront function names (`nuxt-<project>-<env>-viewer-request`) already match.

Bucket names are free: each environment's `S3_BUCKET_NAME` can be any valid name. Before creating it, the deploy checks that the name is available, and stops with an error if the bucket already exists in this account or belongs to another one.

> Because bucket names are free, the role may change **any** S3 bucket in the account (settings, policy, files), though it can never delete one. Use an AWS account that holds only these sites, not one with other data.

**1. Trust policy, [bootstrap/deploy-role-trust.json](bootstrap/deploy-role-trust.json).** It decides who may sign in as the role.
- The account needs the IAM OIDC identity provider `token.actions.githubusercontent.com`, with audience `sts.amazonaws.com`.
- The two subjects let every repository of that owner deploy, to any environment. GitHub sends one of two formats: `repo:<owner>/<repo>:environment:<env>`, or, for repositories using the newer immutable format (now the default for new ones), `repo:<owner>@<owner id>/<repo>@<repo id>:environment:<env>`. The trust policy needs both. To allow fewer, list exact repos instead, for example `repo:my-org/shop:environment:*`. The deploy job runs in a GitHub environment, so a subject like `repo:<owner>/<repo>:ref:refs/heads/main` will **not** match, and sign-in fails.

**2. Permissions policy, [bootstrap/deploy-role-policy.json](bootstrap/deploy-role-policy.json):**

| Needed for | Actions | Resource |
|---|---|---|
| Terraform state | `s3:ListBucket`, `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject` | state bucket, and its objects |
| Site buckets (create + configure) | `s3:CreateBucket`, `s3:ListBucket`, `s3:GetBucket*`, `s3:PutBucket*`, `s3:Get/PutEncryptionConfiguration`, `s3:Get/PutLifecycleConfiguration`, `s3:GetAccelerateConfiguration`, `s3:GetReplicationConfiguration` | any bucket (`*`) |
| Uploading the site | `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject` | any bucket's files (`*/*`) |
| CloudFront distribution, access control, cache clearing | `cloudfront:Get*`, `List*`, `Describe*`, `CreateDistribution`, `CreateDistributionWithTags`, `UpdateDistribution`, `TagResource`, `UntagResource`, `Create/UpdateOriginAccessControl`, `CreateInvalidation` | `*` (these can't be limited by name) |
| CloudFront Function | `cloudfront:Create/Update/PublishFunction` | `function/NAME_PREFIX-*`. If a repo sets `RESOURCE_NAME`, it must start with `NAME_PREFIX-` too |
| Safety | **Deny** `s3:DeleteBucket`, `cloudfront:DeleteDistribution` | `*` |

The role can't delete infrastructure, only files (old site files, and Terraform's state lock). Replacing a CloudFront Function or origin access control (for example after changing `RESOURCE_NAME`) therefore fails until the account owner deletes the old one. The role needs no IAM, ACM or Route 53 permissions: custom domains are attached by the account owner (see "Custom domains").

If the role is missing a permission, the failed deploy lists the exact actions AWS refused, so you can forward them to the account owner.

## Safety checks

Before applying, every deploy checks the plan:
- **Deleting or replacing** infrastructure is blocked. If you really mean it, set `ALLOW_DESTROY=true` on that environment for one run, then remove it.
- **Duplicates are blocked.** Before creating the bucket or the distribution, the deploy looks in AWS for a bucket with the same `S3_BUCKET_NAME`, and a distribution with the same `CF_DESCRIPTION`. A bucket name owned by another AWS account is reported as taken. If one exists but this environment doesn't manage it (for example it was made by hand, or the state was lost), the deploy stops and tells you the `TF_VAR_adopt` value that takes it over instead.

The bucket and distribution also have Terraform `prevent_destroy`, and the deploy role's policy denies deleting them.

## Taking over a site that already exists

For a site that was created by hand, set these on its environment:
```
S3_BUCKET_NAME     = old-bucket
TF_VAR_adopt       = {"bucket_name":"old-bucket","distribution_id":"E1234567890ABC"}
```
The deploy imports them instead of creating new ones. Read the plan in the run summary for what else changes.

## Testing locally

```bash
cd infra
terraform init -backend=false && terraform validate && terraform test   # no AWS needed
```

## Removing an environment

Deletion is deliberately blocked. To remove one:
1. Empty the bucket.
2. Disable, then delete, the distribution in the AWS console.
3. Delete the bucket.
4. Delete `<project>/<env>/terraform.tfstate` from the state bucket.
