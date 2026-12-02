output "single_web_server_public_ip" {
  value       = aws_instance.single_web_server.public_ip
  description = "The public ip address of the web server"
}
