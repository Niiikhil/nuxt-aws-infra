# nuxt-aws-infra

Drop-in AWS hosting and deployment for any static Nuxt site (`nuxi generate`). Copy two folders into a Nuxt repo, push, and it's live on S3 + CloudFront. Each project is self-contained; nothing depends on this repo afterwards.

## Before the first deploy: AWS access

The AWS account owner (for example the client) sets up access once. Send them [infra/bootstrap/deploy-role-trust.json](infra/bootstrap/deploy-role-trust.json) and [infra/bootstrap/deploy-role-policy.json](infra/bootstrap/deploy-role-policy.json), with the placeholders filled in. They create:
- The GitHub **OIDC identity provider** (`token.actions.githubusercontent.com`), so GitHub signs in without stored AWS keys.
- The **deploy role**, with that trust policy and those permissions.
- A private, versioned S3 bucket for **Terraform state**, where Terraform tracks what it created.

Details: [infra/README.md](infra/README.md#aws-access-the-deploy-role-needs).

> **New AWS accounts:** AWS may refuse to create CloudFront distributions until the account is verified (`AccessDenied: Your account must be verified before you can add new CloudFront resources`). The account owner opens a case at [AWS Support](https://console.aws.amazon.com/support/home#/) → *Account and billing*, pastes that error, and you re-run the deploy once AWS confirms. Basic support handles this for free.

## Required GitHub variables

Every deploy needs these five. If one is missing or malformed, the deploy stops before building and names it.

| Variable | Where | Example |
|---|---|---|
| `AWS_OIDC_ROLE_ARN` | repository (or org) | `arn:aws:iam::111111111111:role/github-oidc-static-web-deploy-role` |
| `AWS_REGION` | repository (or org) | `us-east-1` |
| `TF_STATE_BUCKET` | repository (or org) | `client-terraform-state` |
| `S3_BUCKET_NAME` | each environment (`nonprod`, `nonprod-qa`, `main`) | `mysite-prod-assets` |
| `CF_DESCRIPTION` | each environment | `My site - production` |

The account ID is read from the role ARN.

## For every new Nuxt project

**New repo:** click **Use this template** on GitHub, then add your Nuxt app to it.

**Existing Nuxt repo:** copy the two folders in:

```bash
cp -R nuxt-aws-infra/infra nuxt-aws-infra/.github  my-nuxt-app/
cd my-nuxt-app && git add infra .github && git commit -m "Add AWS deploy" && git push
```

Push to `nonprod` → nonprod, `nonprod-qa` → nonprod-qa, `main` → main (production). Each branch deploys to the GitHub environment of the same name. The first deploy creates the infrastructure (about 5–10 minutes, mostly CloudFront rolling out). Later deploys just build and upload. The site URL appears in the run summary and on the repo's Environments page.

Optional per-project settings (SPA mode, redirects, build env) are GitHub variables, listed in [infra/README.md](infra/README.md).

## What's here

```
infra/
  bootstrap/
    deploy-role-trust.json  who may sign in as the deploy role (send to the AWS account owner)
    deploy-role-policy.json what the deploy role may do (send to the AWS account owner)
  main.tf                   S3 bucket, CloudFront, function, bucket policy
  edge-function.js.tftpl    redirects and /about → /about/index.html
  variables.tf, outputs.tf, providers.tf, versions.tf
  imports.tf                take over resources made by hand
  tests/                    terraform test (mocked AWS, no credentials)
.github/
  workflows/deploy.yml      PR checks; build → plan → safety check → apply → upload → invalidate
  actions/nuxt-build/       install + nuxi generate (npm, pnpm or yarn)
  scripts/                  explains AWS errors when a deploy fails
```

## Security notes

- No AWS keys are stored anywhere. Each job gets temporary credentials through GitHub OIDC.
- Only jobs running in a GitHub *environment* (the deploy job) can assume the role. Pull requests can't.
- The role can't touch IAM, and it can't delete buckets or distributions. Its S3 access is limited to the buckets named in its policy. CloudFront distributions can't be limited by name, so it can modify any distribution in the account.
- Add reviewers to each repo's `main` environment to require approval for production deploys.
