# =============================================================================
# TERRAFORM SETTINGS
# Which Terraform CLI version and which provider versions this code needs.
# =============================================================================
terraform {
  required_version = ">= 1.6" # Terraform CLI must be 1.6 or newer

  required_providers {
    aws = {
      source  = "hashicorp/aws" # download the AWS provider from the Terraform Registry
      version = "~> 6.0"        # any 6.x version (>= 6.0, < 7.0)
    }
  }

}

locals {
  http_port    = 80
  any_port     = 0
  any_protocol = "-1"
  tcp_protocol = "tcp"
  all_ips      = ["0.0.0.0/0"]
}

# =============================================================================
# PROVIDER
# Which cloud and region Terraform talks to.
# Credentials come from the AWS CLI profile (export AWS_PROFILE=...).
# =============================================================================


# =============================================================================
# DATA SOURCES (read-only lookups of things that already exist in AWS)
# =============================================================================

# Find the default VPC of this account/region.
# → data.aws_vpc.default.id = "vpc-xxxx" (one value)
data "aws_vpc" "default" {
  default = true
}

# Find which availability zones in this region support t3.micro.
# (us-east-1e doesn't support t3, so it must be excluded.)
# → data.aws_ec2_instance_type_offerings.t3_micro.locations = ["us-east-1a", "us-east-1b", ...]
data "aws_ec2_instance_type_offerings" "t3_micro" {
  location_type = "availability-zone" # answer per AZ (not per region)

  filter {
    name   = "instance-type"
    values = ["t3.micro"]
  }
}

# Find the default VPC's subnets, but ONLY in AZs that support t3.micro.
# Several filters = a subnet must match ALL of them.
# → data.aws_subnets.default.ids = list of subnet IDs
data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }

  filter {
    name   = "availability-zone"
    values = data.aws_ec2_instance_type_offerings.t3_micro.locations
  }
}

# =============================================================================
# INSTANCE SECURITY GROUP
# Firewall for the EC2 instances: allow the web server port from anywhere.
# (The load balancer reaches the instances on this port for traffic and health checks.)
# No egress block → Terraform removes the default "allow all outbound" rule.
# Replies to inbound requests still work (security groups are stateful).
# =============================================================================
resource "aws_security_group" "instance" {
  name = "${var.cluster_name}-instance" # real name in AWS ("instance" is the Terraform nickname)

  ingress {
    from_port   = var.server_port # web server port (8080, declared in variables.tf)
    to_port     = var.server_port
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"] # from any IP
  }
}

# =============================================================================
# LAUNCH TEMPLATE
# The BLUEPRINT for every instance the Auto Scaling Group launches.
# Creates no instance by itself. A change creates a new VERSION (in-place update).
# =============================================================================
resource "aws_launch_template" "example" {
  image_id               = "ami-096ef200a877f36af"          # Amazon Linux 2023 (us-east-1). TODO: replace with data "aws_ami"
  instance_type          = var.instance_type                # free-tier eligible
  vpc_security_group_ids = [aws_security_group.instance.id] # attach the instance SG

  # Startup script, run once at first boot by cloud-init.
  # - base64encode(): launch templates require user_data in base64
  # - <<-EOF strips the common indentation, so #!/bin/bash ends up at the very start
  # - ${var.server_port} is replaced by Terraform BEFORE the script is sent to AWS
  # - python3 instead of busybox: Amazon Linux has no busybox
  user_data = base64encode(templatefile("${path.module}/user-data.sh", {
    server_port = var.server_port
    db_address  = data.terraform_remote_state.db.outputs.address
    db_port     = data.terraform_remote_state.db.outputs.port
  }))


  lifecycle {
    create_before_destroy = true
  }

}

# =============================================================================
# AUTO SCALING GROUP (ASG)
# The "manager": keeps 2–10 instances running from the launch template,
# spread across all default subnets (= several AZs) for high availability,
# registers them in the target group, and replaces any instance the
# load balancer reports as unhealthy (self-healing).
# =============================================================================
resource "aws_autoscaling_group" "example" {
  # Which blueprint to use: this template, always its newest version
  launch_template {
    id      = aws_launch_template.example.id
    version = aws_launch_template.example.latest_version
  }

  vpc_zone_identifier = data.aws_subnets.default.ids   # which subnets to launch in
  target_group_arns   = [aws_alb_target_group.asg.arn] # auto-register new instances in the target group
  health_check_type   = "ELB"                          # trust the load balancer's health checks (not just "is the VM running")

  min_size = var.min_size # always at least 2 instances
  max_size = var.max_size # never more than 10

  # Tag copied onto every instance the ASG launches
  tag {
    key                 = "Name"
    value               = var.cluster_name
    propagate_at_launch = true
  }
}

# =============================================================================
# APPLICATION LOAD BALANCER (ALB)
# The single entrance for visitors. Gives one fixed DNS name
# and spreads traffic across the healthy instances.
# Placed in all default subnets (AWS requires ≥ 2 AZs).
# =============================================================================
resource "aws_alb" "example" {
  name               = var.cluster_name             # real name in AWS
  load_balancer_type = "application"                # HTTP/HTTPS-aware load balancer
  subnets            = data.aws_subnets.default.ids # same subnets as the ASG
  security_groups    = [aws_security_group.alb.id]  # the ALB's own firewall (below)
}

# =============================================================================
# LISTENER
# The ALB's "door": listen on port 80 (HTTP).
# The default_action runs when NO listener rule matches → returns a 404.
# (With the rule below matching "*", the 404 is a safety net.)
# =============================================================================
resource "aws_alb_listener" "http" {
  load_balancer_arn = aws_alb.example.arn # attach this listener to the ALB above
  port              = local.http_port     # 80 (declared in variables.tf)
  protocol          = "HTTP"

  # By default, return a simple 404 page
  default_action {
    type = "fixed-response" # ⚠️ FIX 1: typo. See the notes below.

    fixed_response {
      content_type = "text/plain"
      message_body = "404: page not found"
      status_code  = 404 # HTTP "Not Found"
    }
  }
}

# =============================================================================
# ALB SECURITY GROUP
# Firewall for the load balancer:
# - inbound: HTTP from anywhere (visitors)
# - outbound: everything (needed to reach the instances on 8080 for traffic + health checks)
# =============================================================================
resource "aws_security_group" "alb" {
  name = "${var.cluster_name}-alb"
}

# Allow inbound HTTP requests
resource "aws_security_group_rule" "allow_http_inbound" {
  type              = "ingress"
  security_group_id = aws_security_group.alb.id

  from_port   = local.http_port
  to_port     = local.http_port
  protocol    = local.tcp_protocol
  cidr_blocks = local.all_ips
}

# Allow all outbound requests ("-1" = all protocols, ports 0 = all ports)
resource "aws_security_group_rule" "allow_all_outbound" {
  type              = "egress"
  security_group_id = aws_security_group.alb.id
  from_port         = local.any_port
  to_port           = local.any_port
  protocol          = local.any_protocol
  cidr_blocks       = local.all_ips
}


# =============================================================================
# TARGET GROUP
# The list of servers the ALB can send traffic to (filled automatically by the ASG),
# on port 8080, plus health checks:
# every 15s GET "/" → must answer 200 within 3s.
# 2 successes in a row = healthy (gets traffic), 2 failures = unhealthy (removed).
# =============================================================================
resource "aws_alb_target_group" "asg" {
  name     = var.cluster_name
  port     = var.server_port # send traffic to the instances on 8080
  protocol = "HTTP"
  vpc_id   = data.aws_vpc.default.id # ⚠️ FIX 2: wrong data source. See the notes below.

  health_check {
    path                = "/" # page to check
    protocol            = "HTTP"
    matcher             = "200" # expected answer = OK
    interval            = 15    # check every 15 seconds
    timeout             = 3     # no answer after 3s = failure
    healthy_threshold   = 2     # 2 OKs in a row → healthy
    unhealthy_threshold = 2     # 2 failures in a row → unhealthy
  }
}

# =============================================================================
# LISTENER RULE
# The instruction at the door: for ANY path ("*"), forward the visitor
# to the target group. This is what connects the ALB to the instances.
# =============================================================================
resource "aws_lb_listener_rule" "asg" {
  listener_arn = aws_alb_listener.http.arn # attach to the port-80 listener
  priority     = 100                       # lower number = checked first

  # IF: the requested path matches anything
  condition {
    path_pattern {
      values = ["*"]
    }
  }

  # THEN: send it to the target group
  action {
    type             = "forward"
    target_group_arn = aws_alb_target_group.asg.arn
  }
}

# get this webserver-cluster to read the outputs of the mysql database statefile by using/adding the data source "terraform_remote_state"
data "terraform_remote_state" "db" {
  backend = "s3"
  config = {
    bucket = var.db_remote_state_bucket
    key    = var.db_remote_state_key
    region = "us-east-1"
  }

  defaults = {
    address = "db-not-deployed"
    port    = 3306
  }

}

