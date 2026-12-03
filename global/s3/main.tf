terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  backend "s3" {
    bucket       = "mlawal-terraform-up-and-running-state"
    key          = "global/s3/terraform.ftstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}









provider "aws" {
  region = "us-east-1"



}


resource "aws_s3_bucket" "terraform_state" {
  bucket = "mlawal-terraform-up-and-running-state"

  # Prevent accidental deletion of this s3 bucket
  lifecycle {
    prevent_destroy = true
  }

}
# enable versioning so you can see the full revision history of your state files
resource "aws_s3_bucket_versioning" "enabled" {
  bucket = aws_s3_bucket.terraform_state.id
  versioning_configuration {
    status = "Enabled"
  }


}

# enable server-side encryption by default
resource "aws_s3_bucket_server_side_encryption_configuration" "default" {

  bucket = aws_s3_bucket.terraform_state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }

}

# Explicitly block all public access to the s3 bucket
resource "aws_s3_bucket_public_access_block" "public_access" {
  bucket                  = aws_s3_bucket.terraform_state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true

}

# Policy document: deny ANY request to the bucket that doesn't use HTTPS (TLS).
# Written in HCL with a data source, then converted to JSON for AWS.
data "aws_iam_policy_document" "deny_insecure_transport" {
  statement {
    sid    = "DenyInsecureTransport"
    effect = "Deny"

    principals {
      type        = "*"
      identifiers = ["*"] # applies to everyone
    }

    actions = ["s3:*"] # every S3 action

    resources = [
      aws_s3_bucket.terraform_state.arn,        # the bucket itself
      "${aws_s3_bucket.terraform_state.arn}/*", # every object (file) inside it
    ]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport" # "was this request made over HTTPS?"
      values   = ["false"]             # if NOT → deny
    }
  }
}

# Attach that policy to the bucket.
resource "aws_s3_bucket_policy" "deny_insecure_transport" {
  bucket = aws_s3_bucket.terraform_state.id
  policy = data.aws_iam_policy_document.deny_insecure_transport.json

  # Wait for the public access block first: creating both at the same time can fail
  depends_on = [aws_s3_bucket_public_access_block.public_access]
}


