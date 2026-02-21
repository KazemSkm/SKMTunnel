# SKMTunnel - Site-to-Site IPsec (IKEv2) with strongSwan + XFRM

این ریپو یک پیاده‌سازی امن و عمومی (defensive) برای تونل Site-to-Site بین دو سرور لینوکسی ارائه می‌دهد:

- سرور `IR` با IP عمومی `IR_PUBLIC`
- سرور `OUT` با IP عمومی `OUT_PUBLIC`
- strongSwan + `swanctl`
- XFRM interface (`ipsec0`, `if_id=42`) برای داشتن IP داخلی پایدار
- Port Forwarding (DNAT/SNAT) روی `IR` به سمت سرویس‌های پشت تونل
- مدیریت توسط systemd و بقا بعد از reboot

> این پروژه صرفاً برای ارتباط امن سرویس‌ها روی بستر خصوصی است و هیچ ویژگی پنهان‌سازی/دورزدن یا بدافزاری ندارد.

## معماری

- Subnet تونل: `10.50.0.0/30`
- `IR`: `10.50.0.1/30`
- `OUT`: `10.50.0.2/30`
- XFRM if_id: `42` (قابل تغییر)

## پیش‌نیاز

- Ubuntu/Debian با systemd
- دسترسی root یا sudo
- باز بودن UDP `500` و `4500` بین دو سرور
- غیرفعال نبودن IP forwarding روی سرور IR (اسکریپت‌ها فورواردینگ را با قوانین NAT/forward پوشش می‌دهند)

## ساختار

- `scripts/install.sh` نصب کامل
- `scripts/configure.sh` رندر کانفیگ‌ها از template
- `scripts/status.sh` وضعیت تونل و فایروال
- `scripts/uninstall.sh` حذف best effort
- `config/swanctl/*.template` تمپلیت‌های swanctl
- `systemd/*` یونیت‌های systemd
- `firewall/*` تمپلیت‌های nftables/iptables

## راه‌اندازی سریع

1. ریپو را روی هر دو سرور کپی کنید.
2. فایل env را بسازید:

```bash
cp config/env.example .env
```

3. `.env` را روی هر دو سرور با مقادیر واقعی پر کنید. نمونه:

```env
IR_PUBLIC=203.0.113.10
OUT_PUBLIC=198.51.100.20
DEV_IFACE=eth0
IF_ID=42
IR_TUN_IP=10.50.0.1/30
OUT_TUN_IP=10.50.0.2/30
PSK=change-this-to-a-long-random-secret
FORWARD_RULES=tcp:443->10.50.0.2:8443,udp:5000->10.50.0.2:5000
IPSEC_IFACE=ipsec0
HEALTHCHECK_ENABLE=true
HEALTHCHECK_INTERVAL=60
```

4. نصب روی سرور IR:

```bash
sudo ./scripts/install.sh --role ir --env ./.env
```

5. نصب روی سرور OUT:

```bash
sudo ./scripts/install.sh --role out --env ./.env
```

6. وضعیت را چک کنید:

```bash
sudo ./scripts/status.sh
```

## اجرای دستی (در صورت نیاز)

```bash
sudo swanctl --load-all
sudo swanctl --initiate --child net
```

## Port Forwarding

فرمت `FORWARD_RULES`:

```text
tcp:PUBLIC_PORT->DST_IP:DST_PORT,udp:PUBLIC_PORT->DST_IP:DST_PORT
```

مثال:

```text
tcp:443->10.50.0.2:8443
```

یعنی هر اتصال ورودی روی پورت 443 سرور IR، به `10.50.0.2:8443` در سمت OUT فوروارد می‌شود.

- حالت پیش‌فرض: `nftables` (اگر موجود باشد)
- گزینه جایگزین: `iptables`

```bash
sudo ./scripts/install.sh --role ir --env ./.env --firewall nft
sudo ./scripts/install.sh --role ir --env ./.env --firewall iptables
```

## نمونه سرویس روی تونل (Placeholder)

- روی OUT یک سرویس TCP/UDP روی `10.50.0.2:<port>` بالا بیاورید.
- روی IR برای همان سرویس rule تعریف کنید: `FORWARD_RULES=tcp:<public>->10.50.0.2:<private>`
- سرویس به‌صورت خصوصی از مسیر تونل قابل دسترس می‌شود.

## systemd units

- strongSwan service (auto-detected):
  - `strongswan-swanctl.service` یا `strongswan.service` یا `charon-systemd.service`
- `ipsec-xfrm@ipsec0.service`: ساخت idempotent اینترفیس XFRM
- `tunnel-health.timer` + `tunnel-health.service`: health-check اختیاری

## حالت پیشرفته: Certificate-based auth (اختیاری)

این ریپو به‌صورت پیش‌فرض PSK را اعمال می‌کند. برای حالت certificate-based:

- در `swanctl.conf` مقدار `auth = pubkey` را برای local/remote تنظیم کنید.
- برای local/remote گواهی و کلید تعریف کنید (`certs`/`private`).
- شناسه‌ها (`id`) را با SAN/CN گواهی هماهنگ کنید.
- سپس:

```bash
sudo swanctl --load-all
sudo swanctl --initiate --child net
```

## حذف

```bash
sudo ./scripts/uninstall.sh
```

## عیب‌یابی

راهنمای کامل‌تر:
- `docs/TROUBLESHOOTING.md`
- `docs/SECURITY_NOTES.md`
