#output "single_web_server_public_ip" {
#1 value       = aws_instance.single_web_server.public_ip
#description = "The public ip address of the web server"
#}

#output "asg_name" {
# description = "Name of the autoscaling group"
# value       = aws_autoscaling_group.example.name
#
#}

output "alb_dns_name" {
  value       = aws_alb.example.dns_name
  description = "The domain name of the load balancer"

}

output "asg_name" {
  value       = aws_autoscaling_group.example.name
  description = "The name of the Auto Scaling Group"

}

output "alb_security_group_id" {
  value       = aws_security_group.alb.id
  description = "The ID of the Security Group attached to the load balancer"

}
