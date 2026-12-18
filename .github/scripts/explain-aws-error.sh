#!/usr/bin/env bash
# Called by deploy.yml when a deploy step fails. Reads the step logs in
# $LOG_DIR and turns known AWS errors into a plain explanation of what to fix.
#
# Env: LOG_DIR, ROLE_ARN, ENVIRONMENT, S3_BUCKET_NAME, CF_DESCRIPTION
set -uo pipefail

shopt -s nullglob
logs=("$LOG_DIR"/*.log)
[ ${#logs[@]} -gt 0 ] || exit 0
all=$(cat "${logs[@]}")
found=0
err() { echo "::error title=$1::$2"; found=1; }

# Missing IAM permissions: list each action AWS named, once.
actions=$(grep -oE "(not authorized to perform|is not authorized to perform):? [a-zA-Z0-9-]+:[a-zA-Z0-9]+" <<<"$all" | awk '{print $NF}' | sort -u)
if [ -n "$actions" ]; then
  err "Missing AWS permission" "The deploy role $ROLE_ARN is not allowed to: $(paste -sd ' ' - <<<"$actions"). Ask the AWS account owner to add these to the role (see infra/bootstrap/deploy-role-policy.json)."
elif grep -qE "AccessDenied|Access Denied|403 Forbidden|StatusCode: 403" <<<"$all" && ! grep -q "must be verified" <<<"$all"; then
  err "Access denied" "AWS refused a request from $ROLE_ARN. Compare the role's permissions with infra/bootstrap/deploy-role-policy.json; the failing request is in the log above."
fi

if grep -q "BucketAlreadyExists" <<<"$all"; then
  err "Bucket name taken" "S3 bucket names are global, and '$S3_BUCKET_NAME' already belongs to another AWS account. Set a different S3_BUCKET_NAME on the '$ENVIRONMENT' environment."
fi
if grep -q "BucketAlreadyOwnedByYou" <<<"$all"; then
  err "Bucket already exists" "Bucket '$S3_BUCKET_NAME' already exists in this account but this environment doesn't manage it. Use a new S3_BUCKET_NAME, or take it over with TF_VAR_adopt={\"bucket_name\":\"$S3_BUCKET_NAME\"}."
fi
if grep -q "InvalidBucketName" <<<"$all"; then
  err "Invalid bucket name" "AWS rejected '$S3_BUCKET_NAME' as a bucket name. Use 3-63 lowercase letters, digits, '-' and '.'."
fi
if grep -q "must be verified" <<<"$all"; then
  err "AWS account not verified" "This AWS account can't create CloudFront distributions yet. The account owner must open a case at AWS Support (Account and billing) quoting this error, then re-run the deploy."
fi
if grep -qE "FunctionAlreadyExists|OriginAccessControlAlreadyExists" <<<"$all"; then
  err "Name in use" "A CloudFront function or origin access control with this environment's name already exists. Set a different RESOURCE_NAME on the '$ENVIRONMENT' environment."
fi
if grep -qE "TooMany[A-Za-z]+" <<<"$all"; then
  err "AWS quota reached" "An AWS service quota was reached (see the log above). Request an increase in Service Quotas, or remove unused resources."
fi

[ $found -eq 1 ] || echo "No known AWS error found; see the failing step's log above."
exit 0
