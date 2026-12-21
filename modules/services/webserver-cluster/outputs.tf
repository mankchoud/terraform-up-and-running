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
