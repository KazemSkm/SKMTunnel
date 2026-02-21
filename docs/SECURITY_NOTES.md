# Security Notes

## Scope

این پروژه برای برقراری ارتباط خصوصی و امن Site-to-Site بین دو سرور تحت کنترل شما طراحی شده است.

## Cryptography defaults

- IKE proposals:
  - `aes256gcm16-prfsha384-ecp384`
  - fallback: `aes256-sha256-modp2048`
- ESP proposals:
  - `aes256gcm16-ecp384`
  - fallback: `aes256-sha256-modp2048`
- DPD: فعال با `dpd_action=restart`

## PSK guidance

- PSK را طولانی، تصادفی، و یونیک انتخاب کنید.
- PSK را در git commit نکنید.
- مجوز فایل‌های secret را محدود نگه دارید (`0600`/`0640`).

## Network hardening

- فقط پورت‌های لازم را باز کنید (`UDP/500`, `UDP/4500`, و public ports موردنیاز).
- دسترسی SSH را محدود کنید (ACL, key-only auth).
- نرخ‌محدودسازی و fail2ban برای سرویس‌های public در نظر بگیرید.

## Operational recommendations

- به‌روزرسانی امنیتی سیستم‌عامل و strongSwan را منظم اعمال کنید.
- مانیتورینگ دوره‌ای SAها، RTT تونل، و health-check را فعال نگه دارید.
- اگر نیاز به identity قوی‌تر دارید، از certificate-based mode استفاده کنید.

## Non-goals

- این پروژه شامل هیچ تکنیک stealth، obfuscation، یا bypass نیست.
