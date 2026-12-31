output "public_ip" {
  value = aws_eip.wireguard.public_ip
}

output "instance_id" {
  value = aws_instance.wireguard.id
}

output "private_ip" {
  value = aws_instance.wireguard.private_ip
}
