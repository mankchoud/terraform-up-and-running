# Terraform: Up & Running — hands-on lab

My hands-on work following *Terraform: Up & Running* (Yevgeniy Brikman), built step by step and adapted to current AWS (launch templates instead of the deprecated launch configurations).

## Current stage: web server cluster behind a load balancer

An Auto Scaling Group keeps 2–10 identical EC2 instances running across all default subnets (several AZs). An Application Load Balancer gives a single DNS name and only sends traffic to instances that pass health checks. If an instance fails, the ASG replaces it automatically.

## Architecture

```text
                           INTERNET
                              │
                              │  http://<alb_dns_name>  (port 80)
                              ▼
┌────────────────────────────────────────────────────────────┐
│ aws_security_group "alb"   in: port 80 from anywhere       │
│                            out: all                        │
│ ┌────────────────────────────────────────────────────────┐ │
│ │ aws_alb "example"   (in all default subnets)           │ │
│ │  └─ aws_alb_listener "http"   (port 80)                │ │
│ │      ├─ aws_lb_listener_rule "asg":  "*" → forward     │ │
│ │      └─ default_action → 404 "page not found"          │ │
│ └────────────────────────────────────────────────────────┘ │
└─────────────────────────────┬──────────────────────────────┘
                              │  forward
                              ▼
┌────────────────────────────────────────────────────────────┐
│ aws_alb_target_group "asg"                                 │
│   port 8080 | health check: GET / → 200 every 15s          │
│   2 OKs in a row = healthy | 2 fails in a row = removed    │
└──────────────┬──────────────┬──────────────────────────────┘
               ▲              │
     registers │              │  forwards to healthy instances only
     instances │              ▼
┌──────────────┴──────────────┴──────────────────────────────┐
│ aws_autoscaling_group "example"   min 2 / max 10           │
│   uses ──► aws_launch_template "example"                   │
│            (AMI, t3.micro, user_data: python on 8080)      │
│   in   ──► data.aws_subnets.default                        │
│              ├─► data.aws_vpc.default                      │
│              └─► data.aws_ec2_instance_type_offerings      │
│                                                            │
│   ┌──────────────┐   ┌──────────────┐                      │
│   │ Instance 1   │   │ Instance 2   │  aws_security_group  │
│   │ python :8080 │   │ python :8080 │  "instance":         │
│   └──────────────┘   └──────────────┘  in: port 8080       │
└────────────────────────────────────────────────────────────┘
```

### Same architecture as a Mermaid diagram (rendered by GitHub)

```mermaid
flowchart TB
    user([Internet]) -->|"HTTP :80"| alb

    subgraph sg_alb["aws_security_group.alb — in: 80 / out: all"]
        alb["aws_alb.example<br/>(all default subnets)"]
        listener["aws_alb_listener.http<br/>port 80"]
        rule["aws_lb_listener_rule.asg<br/>path * → forward"]
        default404["default_action<br/>404 page not found"]
        alb --> listener
        listener --> rule
        listener -.->|no rule matched| default404
    end

    rule --> tg["aws_alb_target_group.asg<br/>port 8080 · health check GET / → 200"]

    subgraph asg["aws_autoscaling_group.example — min 2 / max 10"]
        i1["Instance 1<br/>python :8080"]
        i2["Instance 2<br/>python :8080"]
    end

    tg -->|healthy only| i1
    tg -->|healthy only| i2
    asg -.->|registers instances| tg
    asg -->|uses| lt["aws_launch_template.example<br/>AMI · t3.micro · user_data"]
    asg -->|launches in| subnets["data.aws_subnets.default"]
    subnets -->|filter vpc-id| vpc["data.aws_vpc.default"]
    subnets -->|filter availability-zone| offers["data.aws_ec2_instance_type_offerings.t3_micro<br/>AZs that support t3.micro"]
```

## How the pieces connect

| Resource | Role | Linked to |
|---|---|---|
| `data.aws_vpc.default` | Looks up the default VPC | used by subnets lookup and target group |
| `data.aws_ec2_instance_type_offerings.t3_micro` | Lists the AZs that support `t3.micro` in this region | subnets lookup |
| `data.aws_subnets.default` | Lists the default VPC's subnets, only in AZs that support `t3.micro` | ASG + ALB placement |
| `aws_security_group.instance` | Instance firewall: port 8080 in | launch template |
| `aws_launch_template.example` | Blueprint for each instance (AMI, type, `user_data`) | ASG |
| `aws_autoscaling_group.example` | Keeps 2–10 instances running, self-heals | launch template, subnets, target group |
| `aws_security_group.alb` | ALB firewall: port 80 in, all out | ALB |
| `aws_alb.example` | Single public entry point (DNS name) | subnets, ALB security group |
| `aws_alb_listener.http` | Listens on port 80, default 404 | ALB |
| `aws_lb_listener_rule.asg` | Path `*` → forward to target group | listener, target group |
| `aws_alb_target_group.asg` | Healthy-instance list + health checks | VPC, ASG |

## Request flow

1. Visitor opens `http://<alb_dns_name>`.
2. The ALB security group allows port 80.
3. The listener on port 80 checks its rules: `*` matches → forward.
4. The target group picks a **healthy** instance.
5. The instance security group allows port 8080.
6. Python's HTTP server answers `Hello, World`.

## Usage

```bash
terraform init
terraform fmt && terraform validate && tflint
terraform plan
terraform apply
# wait 2–3 minutes for instances to boot and pass health checks
curl http://$(terraform output -raw alb_dns_name)
terraform destroy   # the load balancer is billed hourly
```

## Notes

- Inputs: `server_port` (instance port, 8080) and `http_port` (ALB port, 80) in `variables.tf`.
- Output: `alb_dns_name` in `outputs.tf`.
- AMI is Amazon Linux 2023 (no busybox), so the web server uses `python3 -m http.server`.
- Launch configurations can't be created in newer AWS accounts, so this lab uses `aws_launch_template`.
- Not every instance type exists in every AZ (`us-east-1e` has no `t3`). Subnets are filtered with `aws_ec2_instance_type_offerings`, so the code works in any region without a hardcoded AZ list.
- The ASG uses the `AWSServiceRoleForAutoScaling` service-linked role. AWS creates it on the first ASG in an account; on a brand-new account the first apply can fail while the role propagates, and a second apply succeeds.

## Progress log

| Step | What was added |
|---|---|
| 1 | Single EC2 instance (hardcoded values) |
| 2 | Web server with `user_data` + security group on 8080 |
| 3 | Version constraints (`required_version`, `required_providers`) + TFLint |
| 4 | `server_port` input variable, outputs, interpolation in `user_data` |
| 5 | Cluster: launch template + Auto Scaling Group + Application Load Balancer |
| 6 | Subnets filtered to AZs that support `t3.micro` |