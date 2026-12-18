# `terraform test` in infra/ (also runs on every pull request). Uses a mocked AWS provider, so
# no credentials are needed and nothing is created.

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
  mock_resource "aws_cloudfront_function" {
    defaults = { arn = "arn:aws:cloudfront::111111111111:function/nuxt-shop-dev-viewer-request" }
  }
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::nuxt-shop-dev-111111111111" }
  }
  mock_resource "aws_cloudfront_distribution" {
    defaults = {
      arn            = "arn:aws:cloudfront::111111111111:distribution/EMOCK"
      domain_name    = "dmock.cloudfront.net"
      hosted_zone_id = "Z2FDTNDATAQYW2"
    }
  }
}


variables {
  project        = "shop"
  environment    = "dev"
  aws_account_id = "111111111111"
  aws_region     = "us-east-1"
}

run "prerendered_site_defaults" {
  command = apply

  assert {
    # The bucket id itself is mocked; the OAC description carries the computed name.
    condition     = aws_cloudfront_origin_access_control.site.description == "CloudFront access to nuxt-shop-dev-111111111111"
    error_message = "Default bucket name should be <name>-<account id>."
  }
  assert {
    condition     = strcontains(aws_cloudfront_function.viewer_request.code, "var REWRITE_TO_INDEX = true;")
    error_message = "Pre-rendered sites need the index.html rewrite."
  }
  assert {
    condition     = alltrue([for e in aws_cloudfront_distribution.site.custom_error_response : e.response_code == 404 && e.response_page_path == "/404.html"])
    error_message = "Pre-rendered sites should serve /404.html with status 404."
  }
  assert {
    condition     = aws_cloudfront_distribution.site.viewer_certificate[0].cloudfront_default_certificate
    error_message = "Should use the default CloudFront certificate (custom domains are attached by the account owner)."
  }
  assert {
    condition     = output.site_url == "https://dmock.cloudfront.net"
    error_message = "site_url should be the CloudFront domain."
  }
}

run "spa_mode_and_redirects" {
  command = apply

  variables {
    spa_mode  = true
    redirects = { "/old/" = "/new", "/" = "/home" }
  }

  assert {
    condition     = strcontains(aws_cloudfront_function.viewer_request.code, "var REWRITE_TO_INDEX = false;")
    error_message = "SPA mode must not rewrite to index.html."
  }
  assert {
    condition     = strcontains(aws_cloudfront_function.viewer_request.code, jsonencode({ "/old" = "/new", "/" = "/home" }))
    error_message = "Redirect keys should lose their trailing slash (except \"/\")."
  }
  assert {
    condition     = alltrue([for e in aws_cloudfront_distribution.site.custom_error_response : e.response_code == 200 && e.response_page_path == "/200.html"])
    error_message = "SPA mode should fall back to /200.html with status 200."
  }
}

run "invalid_project_is_rejected" {
  command = plan

  variables {
    project = "Bad_Name"
  }

  expect_failures = [var.project]
}

run "custom_names_per_environment" {
  command = apply

  variables {
    bucket_name   = "mysite-prod-assets"
    resource_name = "mysite-prod"
  }

  assert {
    condition     = aws_s3_bucket.site.bucket == "mysite-prod-assets"
    error_message = "S3_BUCKET_NAME should set the bucket name."
  }
  assert {
    condition     = aws_cloudfront_function.viewer_request.name == "mysite-prod-viewer-request"
    error_message = "RESOURCE_NAME should name the CloudFront function."
  }
  assert {
    condition     = aws_cloudfront_origin_access_control.site.name == "mysite-prod-oac"
    error_message = "RESOURCE_NAME should name the access control."
  }
  assert {
    condition     = aws_cloudfront_distribution.site.comment == "mysite-prod" && aws_cloudfront_distribution.site.tags["Name"] == "mysite-prod"
    error_message = "RESOURCE_NAME should label the distribution."
  }
}

run "cloudfront_description_sets_comment" {
  command = apply

  variables {
    resource_name          = "mysite-prod"
    cloudfront_description = "Client site - production"
  }

  assert {
    condition     = aws_cloudfront_distribution.site.comment == "Client site - production"
    error_message = "CF_DESCRIPTION should set the distribution's comment."
  }
  assert {
    condition     = aws_cloudfront_function.viewer_request.name == "mysite-prod-viewer-request"
    error_message = "CF_DESCRIPTION must not change the function name."
  }
}

run "too_long_cloudfront_description_is_rejected" {
  command = plan

  variables {
    cloudfront_description = join("", [for i in range(129) : "x"])
  }

  expect_failures = [var.cloudfront_description]
}

run "invalid_bucket_name_is_rejected" {
  command = plan

  variables {
    bucket_name = "My_Bucket"
  }

  expect_failures = [var.bucket_name]
}

run "invalid_resource_name_is_rejected" {
  command = plan

  variables {
    resource_name = "has spaces"
  }

  expect_failures = [var.resource_name]
}
