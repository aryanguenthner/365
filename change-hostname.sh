#!/bin/bash
read -p "Enter new hostname: " new_hostname
sudo hostnamectl set-hostname "$new_hostname"
sudo sed -i "s/127.0.1.1.*/127.0.1.1\t$new_hostname/g" /etc/hosts
echo "Hostname successfully updated to: $(hostname)"
exec bash
