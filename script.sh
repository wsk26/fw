#!/bin/bash
set -e

echo "==> Настройка базовых параметров..."
hostnamectl set-hostname fw.ws.kz
timedatectl set-timezone Asia/Almaty
apt-get update -y
export DEBIAN_FRONTEND=noninteractive
apt-get install -y locales nftables squid wireguard

sed -i 's/# en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen
locale-gen
update-locale LANG=en_US.UTF-8

echo "==> Настройка сети и форвардинга..."
cat <<EOF > /etc/network/interfaces
auto lo
iface lo inet loopback

auto ens3
iface ens3 inet static
    address 1.1.1.10/24
iface ens3 inet6 static
    address 2001:db8:1111::10/64

auto ens4
iface ens4 inet static
    address 10.1.10.1/24
iface ens4 inet6 static
    address 2001:db8:1001:10::1/64

auto ens5
iface ens5 inet static
    address 10.1.20.1/24
iface ens5 inet6 static
    address 2001:db8:1001:20::1/64
EOF

echo "net.ipv4.ip_forward=1" >> /etc/sysctl.conf
echo "net.ipv6.conf.all.forwarding=1" >> /etc/sysctl.conf
sysctl -p
systemctl restart networking

echo "==> Настройка nftables..."
cat <<EOF > /etc/nftables.conf
flush ruleset
table inet filter {
    chain forward {
        type filter hook forward priority 0; policy accept;
    }
}
table ip nat {
    chain prerouting {
        type nat hook prerouting priority -100; policy accept;
        # DNAT HTTP/HTTPS/DNS на HA-Proxy VIP
        iif "ens3" tcp dport { 80, 443, 53 } dnat to 10.1.20.20
        iif "ens3" udp dport 53 dnat to 10.1.20.20
        # Прозрачный прокси
        iif "ens4" tcp dport 80 redirect to :3128
    }
    chain postrouting {
        type nat hook postrouting priority 100; policy accept;
        oif "ens3" masquerade
    }
}
EOF
systemctl enable --now nftables
nft -f /etc/nftables.conf

echo "==> Настройка прозрачного Squid..."
cat <<EOF > /etc/squid/squid.conf
http_port 3128 intercept
acl localnet src 10.1.10.0/24
http_access allow localnet
http_access deny all
request_header_add x-secured-by "ws-proxy" all
EOF
systemctl restart squid

echo "==> Готово! Межсетевой экран настроен."

rm -f /root/script.sh