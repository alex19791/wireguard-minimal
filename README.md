# WireGuard Minimal

Установка собственного VPN на чистый VPS (Ubuntu/Debian) и Linux-клиент (Raspberry Pi OS, Ubuntu/Debian).

## 1. Подготовь сервер

Возьми VPS с публичным IPv4 и установленной Ubuntu или Debian. Запиши IP, SSH-логин и пароль. В firewall панели провайдера разреши TCP 22 (SSH) и UDP 51820 (WireGuard).

Подключись к серверу с компьютера:

```bash
ssh root@SERVER_IP
```

Вместо SERVER_IP введи IP своего VPS. Если провайдер выдал другой логин с sudo, используй его вместо root. При первом подключении сверь отпечаток SSH-ключа с отпечатком в консоли провайдера и подтверди доверие.

## 2. Установи WireGuard на сервере

В терминале VPS выполни команды по порядку:

```bash
sudo apt update
sudo apt install -y git
cd ~
git clone https://github.com/alex19791/wireguard-minimal.git
cd wireguard-minimal
sudo bash setup-server.sh
```

Дождись сообщения `Server ready.` Если появилась ошибка, остановись.

## 3. Установи WireGuard на клиенте

На Raspberry Pi или другом Linux-компьютере открой локальный терминал (не SSH):

```bash
sudo apt update
sudo apt install -y git
cd ~
git clone https://github.com/alex19791/wireguard-minimal.git
cd wireguard-minimal
bash setup-linux.sh
```

Введи по запросу установщика:

- Server public IPv4 address: IP VPS.
- SSH username: root (или свой SSH-логин).
- Client number: 2 для первого устройства, 3 для второго и так далее.
- Пароль sudo: пароль пользователя Linux-клиента.
- При запросе SSH сверь отпечаток сервера и введи пароль VPS, если он требуется.
- Install persistent kill switch now?: y.
- Type YES to install: YES.

Дождись сообщения `Linux client ready.` При ошибке остановись. Ключи, конфигурации и автозапуск настраиваются автоматически.

## 4. Проверь VPN

На клиенте:

```bash
systemctl is-active wg-quick@wg0 wg-killswitch
sudo wg show
```

Обе службы должны быть active. В выводе wg show должен быть недавний latest handshake.

Открой в браузере https://ipleak.net/. Внешний IPv4 должен совпадать с IP VPS. Домашний IPv4, IPv6 и DNS провайдера не должны обнаруживаться.

## 5. Проверь kill switch и автозапуск

На клиенте останови VPN:

```bash
sudo systemctl stop wg-quick@wg0
ping -c 3 -W 2 1.1.1.1
```

Ответов от 1.1.1.1 быть не должно. Проверь также, что новые страницы в браузере не загружаются.

Включи VPN обратно:

```bash
sudo systemctl start wg-quick@wg0
sudo reboot
```

После перезагрузки повтори проверки из пункта 4. Если всё успешно, установка закончена. Пользуйся VPN: он запускается автоматически.

---

## Управление после установки

На VPS для просмотра клиентов, трафика, удаления клиента или перезапуска VPN:

```bash
sudo wg-manager
```

На клиенте для временного перехода на обычный интернет:

```bash
cd ~/wireguard-minimal
sudo bash wg-killswitch.sh off
sudo systemctl stop wg-quick@wg0
```

Для возврата к VPN с защитой:

```bash
cd ~/wireguard-minimal
sudo bash wg-killswitch.sh on
sudo systemctl start wg-quick@wg0
```

Важно: VPN и kill switch работают для всей ОС. При включённой защите прямой интернет и доступ к локальной сети заблокированы, за исключением необходимых служебных пакетов. Туннель обеспечивает выход в интернет по IPv4. Kill switch защищает при обычном обрыве VPN, но не гарантирует защиту при отказе загрузки или удалении правил firewall.

Репозиторий: https://github.com/alex19791/wireguard-minimal
