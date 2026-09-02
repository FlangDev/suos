# SUOS — Развертывание на VPS

Инструкция по разворачиванию системы управления отпусками на VPS с использованием Docker и Nginx.

## Требования

### Сервер

- CPU: 1–2 ядра
- RAM: от 2 GB (на 2 GB рекомендуется swap 2 GB)
- Диск: от 10 GB
- ОС: Ubuntu 22.04 / 24.04 или совместимый Linux

### Установка зависимостей

```bash
sudo apt update
sudo apt install -y docker.io docker-compose-v2 git nginx
```

Запуск Docker и доступ без `sudo` (после команды перелогиньтесь или выполните `newgrp docker`):

```bash
sudo systemctl enable --now docker
sudo usermod -aG docker "$USER"
```

Откройте порты 22 (SSH), 80 (HTTP) и 443 (HTTPS).

## Клонирование репозитория

```bash
git clone https://github.com/FlangDev/suos.git
cd suos
```

## Настройка переменных окружения

Создайте файл `.env` на основе примера:

```bash
cp .env.example .env
```

Сгенерируйте секреты (Python 3 входит в Ubuntu):

```bash
python3 << 'PY'
import hmac, hashlib, base64, json, secrets

def b64url(data):
    if isinstance(data, str):
        data = data.encode()
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()

def jwt_encode(payload, secret):
    header = b64url(json.dumps({"alg": "HS256", "typ": "JWT"}, separators=(",", ":")))
    body = b64url(json.dumps(payload, separators=(",", ":")))
    sig = hmac.new(secret.encode(), f"{header}.{body}".encode(), hashlib.sha256).digest()
    return f"{header}.{body}.{b64url(sig)}"

secret = secrets.token_urlsafe(48)
base = {"iss": "supabase", "iat": 1700000000, "exp": 2000000000}
print("POSTGRES_PASSWORD=" + secrets.token_urlsafe(32))
print("JWT_SECRET=" + secret)
print("ANON_KEY=" + jwt_encode({**base, "role": "anon"}, secret))
print("SERVICE_ROLE_KEY=" + jwt_encode({**base, "role": "service_role"}, secret))
PY
```

Подставьте значения в `.env` и укажите свой домен (один и тот же для сайта и API):

```bash
API_EXTERNAL_URL=https://your-domain.com
SITE_URL=https://your-domain.com
```

Описание остальных переменных — в `.env.example`. SMTP нужен для писем подтверждения; для теста можно включить `ENABLE_EMAIL_AUTOCONFIRM=true`.

## Запуск

```bash
docker compose up -d
```

Контейнеры слушают только localhost: фронтенд на `:8080`, API (Kong) на `:8000`. Наружу их выводит Nginx.

## Настройка Nginx

Отключите дефолтный сайт и создайте `/etc/nginx/sites-available/suos`:

```bash
sudo rm -f /etc/nginx/sites-enabled/default
sudo nano /etc/nginx/sites-available/suos
```

Содержимое файла (замените `your-domain.com`):

```nginx
map $http_upgrade $connection_upgrade {
    default upgrade;
    ''      close;
}

server {
    listen 80;
    server_name your-domain.com;

    client_max_body_size 20m;

    location ^~ /.well-known/acme-challenge/ {
        root /var/www/html;
    }

    location ~ ^/(auth|rest|realtime|graphql|storage|functions)(/|$) {
        proxy_pass http://127.0.0.1:8000;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection $connection_upgrade;
    }

    location / {
        proxy_pass http://127.0.0.1:8080;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

Активируйте конфигурацию:

```bash
sudo ln -s /etc/nginx/sites-available/suos /etc/nginx/sites-enabled/
sudo nginx -t
sudo systemctl reload nginx
```

## HTTPS (Let's Encrypt)

```bash
sudo apt install -y certbot python3-certbot-nginx
sudo certbot --nginx -d your-domain.com
```

## Проверка

Откройте в браузере `https://your-domain.com`

Проверка через curl:

```bash
curl -I https://your-domain.com
curl -I http://127.0.0.1:8080
source .env
curl -s -H "apikey: $ANON_KEY" http://127.0.0.1:8000/auth/v1/health
```

Статус контейнеров:

```bash
docker compose ps
```
