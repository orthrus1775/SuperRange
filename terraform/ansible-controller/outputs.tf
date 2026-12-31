output "public_ip" {
  value = aws_eip.ansible.public_ip
}

output "instance_id" {
  value = aws_instance.ansible.id
}

output "private_ip" {
  value = aws_instance.ansible.private_ip
}
