# Attackboxes configuration in GOAD-compatible format
"attackbox-1" = {
  name               = "attackbox-1"
  linux_sku          = "24_04-lts-gen2"
  linux_version      = "latest"
  ami                = "ami-0158cbc3c8e9ef377"
  private_ip_address = "{{ip_range}}.51"
  password           = "GoCyber2027!!"
  instance_type      = "t2.xlarge"
  size               = "t2.xlarge"
  volume_size        = 60
}