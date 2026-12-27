#!/bin/bash
set -ex

# Payment Gateway Server

dnf update -y

id svc-discover &>/dev/null || useradd -m -s /bin/bash svc-discover
echo "svc-discover:sbi@Disc0very2024" | chpasswd

sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication yes/' /etc/ssh/sshd_config
sed -i 's/^#\?UsePAM.*/UsePAM yes/' /etc/ssh/sshd_config

systemctl restart sshd

dnf install -y nginx
dnf install -y iproute
dnf install -y python3
dnf install -y net-snmp net-snmp-utils

cat > /etc/snmp/snmpd.conf <<EOF
rocommunity sbi123 10.0.1.0/24
syslocation SBI Sydney DC - Payment Gateway
syscontact payments@sbi.com
sysName sbi-syd-gw-lnx-02
EOF

systemctl enable nginx
systemctl start nginx

systemctl enable snmpd
systemctl start snmpd

nohup python3 -m http.server 8443 > /tmp/payment-gw.log 2>&1 &

echo "Setup Complete!"
