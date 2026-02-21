# Troubleshooting

## 1) بررسی سرویس‌ها

```bash
systemctl status strongswan-swanctl.service strongswan.service charon-systemd.service --no-pager
systemctl status ipsec-xfrm@ipsec0.service --no-pager
systemctl status tunnel-health.timer tunnel-health.service --no-pager
```

## 2) لاگ‌ها

```bash
journalctl -u ipsec-xfrm@ipsec0.service -b --no-pager
journalctl -u strongswan-swanctl.service -b --no-pager
journalctl -u strongswan.service -b --no-pager
journalctl -u charon-systemd.service -b --no-pager
journalctl -u tunnel-health.service -b --no-pager
```

## 3) وضعیت SAها

```bash
swanctl --list-sas
swanctl --list-conns
swanctl --list-authorities
```

## 4) بارگذاری مجدد و Initiate

```bash
swanctl --load-all
swanctl --initiate --child net
```

## 5) بررسی XFRM و route

```bash
ip -d link show ipsec0
ip addr show ipsec0
ip route show | grep 10.50.0.
ip xfrm state
ip xfrm policy
```

## 6) Packet capture

```bash
tcpdump -ni any udp port 500 or udp port 4500
tcpdump -ni ipsec0 host 10.50.0.1 or host 10.50.0.2
```

## 7) مشکلات رایج

- UDP 500/4500 بسته است: IKE/ESP بالا نمی‌آید.
- `DEV_IFACE` اشتباه است: interface xfrm درست bind نمی‌شود.
- `IF_ID` در دو سمت یکسان نیست: ترافیک child SA روی interface مچ نمی‌شود.
- PSK یا ID ناسازگار است: `AUTH_FAILED` در لاگ charon دیده می‌شود.
- route به سمت `10.50.0.x` روی `ipsec0` وجود ندارد.
- قوانین فایروال DNAT/SNAT یا FORWARD صحیح اعمال نشده‌اند.
