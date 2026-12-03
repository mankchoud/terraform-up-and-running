# backend.hcl — shared S3 backend settings for every Terraform project in this repo.
# Each project only defines its own "key" in its backend block.
# Usage: terraform init -backend-config=<path to this file>

bucket       = "mlawal-terraform-up-and-running-state"
region       = "us-east-1"
encrypt      = true # encrypt state files at rest
use_lockfile = true # native S3 state locking (Terraform >= 1.10, no DynamoDB)