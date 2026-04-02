# SUOS — Развертывание на VPS

Инструкция по разворачиванию системы управления отпусками на VPS с использованием Docker и Nginx.

## Требования

### Сервер

- CPU: 1–2 ядра
- RAM: от 1 GB (рекомендуется 2 GB)
- Диск: от 10 GB
- ОС: Ubuntu 22.04 или совместимый Linux

### Установка зависимостей

```bash
sudo apt update
sudo apt install -y docker.io docker-compose git nginx
```

Запуск Docker:

```bash
sudo systemctl enable docker
sudo systemctl start docker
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

Отредактируйте `.env`:

```bash
nano .env
```

Описание всех переменных находится в `.env.example`.

## Запуск

```bash
docker compose up -d
```

## Настройка Nginx

Создайте файл `/etc/nginx/sites-available/suos`:

```bash
sudo nano /etc/nginx/sites-available/suos
```

Содержимое файла:

```nginx
server {
    server_name your-domain.com;

    location / {
        proxy_pass http://localhost:8000;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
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
curl -I http://localhost:8000
```

Статус контейнеров:

```bash
docker compose ps
```
