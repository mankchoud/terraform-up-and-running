terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Partial configuration: shared settings come from ../../backend.hcl
  backend "s3" {
    key = "workspaces-example/terraform.tfstate"
  }
}

provider "aws" {
  region = "us-east-1"
}

# Latest Amazon Linux 2023 AMI in this region (no hardcoded ID)
data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-*-x86_64"]
  }
}

resource "aws_instance" "example" {
  ami           = data.aws_ami.al2023.id
  instance_type = "t3.micro"

  tags = {
    # terraform.workspace = name of the current workspace → shows in the console
    Name = "workspaces-example-${terraform.workspace}"
  }
}
