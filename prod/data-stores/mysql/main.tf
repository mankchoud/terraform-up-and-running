terraform {
  backend "s3" {

    key = "prod/data-stores/mysql/terraform.tfstate"

  }
}




provider "aws" {
  region = "us-east-1"
}

resource "aws_db_instance" "example" {
  identifier_prefix       = "terraform-up-and-running-prod"
  engine                  = "mysql"
  allocated_storage       = 20             # MySQL minimum is 20 GB; 10 will fail next
  instance_class          = "db.t4g.micro" # or "db.t3.micro"
  skip_final_snapshot     = true
  db_name                 = "example_database"
  backup_retention_period = 1 # stay within free-plan limits

  username = var.db_username
  password = var.db_password
}
