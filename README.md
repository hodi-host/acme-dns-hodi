# acme-dns-hodi

Get Let's Encrypt (or any ACME) certificates, wildcards included, for domains whose DNS is
managed at [Hodi](https://hodi.host), with the DNS-01 challenge. Works with **acme.sh**,
**certbot** and **lego** (and so Traefik and Caddy setups built on lego).

It adds the `_acme-challenge` TXT record through the [Hodi API](https://hodi.host/api/),
then removes it once the certificate is issued.

Which domains: a domain registered at Hodi, or the main domain of a Hodi hosting account. The
domain must use Hodi's name servers.

## 1. Create an API key

On [hodi.host/api/keys/](https://hodi.host/api/keys/), create a key with **change** access.
To limit it, tick only the domains (or the hosting) it is for: a fenced key cannot touch
anything else.

## 2a. acme.sh

```sh
cp dns_hodi.sh ~/.acme.sh/dnsapi/
export HODI_API_KEY="hodi_sk_..."
acme.sh --issue --dns dns_hodi -d example.com -d '*.example.com'
```

acme.sh saves the key in its account config: renewals need nothing more.

## 2b. certbot

With certbot installed by pip (or in Docker), prefer the real plugin:
[certbot-dns-hodi](https://github.com/hodi-host/certbot-dns-hodi) (`pip install
certbot-dns-hodi`). The hook below is for certbot installed with snap, which does not see pip
packages.

```sh
sudo install -d -m 755 /opt/acme-dns-hodi /etc/hodi
sudo install -m 755 dns_hodi.sh hodi-hook.sh /opt/acme-dns-hodi/
echo 'HODI_API_KEY="hodi_sk_..."' | sudo tee /etc/hodi/acme.conf >/dev/null
sudo chmod 600 /etc/hodi/acme.conf

sudo certbot certonly --manual --preferred-challenges dns \
  --manual-auth-hook "/opt/acme-dns-hodi/hodi-hook.sh auth" \
  --manual-cleanup-hook "/opt/acme-dns-hodi/hodi-hook.sh cleanup" \
  -d example.com -d '*.example.com'
```

certbot remembers the hooks, so `certbot renew` works as is.

## 2c. lego

```sh
export HODI_CONFIG=/etc/hodi/acme.conf   # or HODI_API_KEY=...
EXEC_PATH=/opt/acme-dns-hodi/hodi-hook.sh \
  lego --email you@example.com --dns exec -d example.com -d '*.example.com' run
```

## Settings

| Variable | Meaning |
| --- | --- |
| `HODI_API_KEY` | API key (`hodi_sk_...`). Required. |
| `HODI_CONFIG` | Hook only: file holding the settings, default `/etc/hodi/acme.conf`. |
| `HODI_PROPAGATION` | Hook only (certbot): seconds to wait after adding the record, default 60. |
| `HODI_DEBUG` | Hook only: set to 1 to print API answers. |

## Notes

- Changes are locked on the zone serial: when two records are added at once (a certificate for
  `example.com` and `*.example.com`) or the zone changes meanwhile, the plugin reads the zone
  again and retries.
- Only `_acme-challenge` TXT records holding the challenge value are ever removed.
- Requires `curl` (the hook) and a POSIX shell.

## Français

Certificats Let's Encrypt (wildcards compris) pour les domaines dont le DNS est chez Hodi, par
le défi DNS-01, avec acme.sh, certbot ou lego. Créez une clé API avec le droit de modification
sur [hodi.host/api/keys/](https://hodi.host/api/keys/) (limitée aux domaines voulus si vous le
souhaitez), puis suivez la section qui correspond à votre outil ci-dessus. Le domaine doit
utiliser les serveurs de noms de Hodi.

## License

MIT
