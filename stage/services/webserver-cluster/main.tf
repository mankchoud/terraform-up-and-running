terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"

    }
  }

  backend "s3" {
    key = "stage/services/webserver-cluster/terraform.tfstate"

  }
}
# Partial configuration: shared settings come from ../../../backend.hcl

provider "aws" {

  region = "us-east-1"

}

# Call the reusable web server cluster module
module "webserver_cluster" {
  source = "../../../modules/services/webserver-cluster"

  cluster_name           = "webservers-stage"
  db_remote_state_bucket = "mlawal-terraform-up-and-running-state"
  db_remote_state_key    = "stage/data-stores/mysql/terraform.tfstate"

  instance_type = "t3.micro"
  min_size      = 2
  max_size      = 2

}



