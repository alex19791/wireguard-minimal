# WireGuard Minimal — руководство по Linux

Редакция: 09.12.2026. Репозиторий: https://github.com/alex19791/wireguard-minimal

## 1. Перед началом

Комплект предназначен для собственного VPN на VPS с Ubuntu/Debian и Linux-клиента (в том числе Raspberry Pi OS). Повторное развёртывание успешно испытано на Ubuntu 26.04 и Raspberry Pi. Другие версии ОС, аварийные сценарии и отсутствие утечек во время ранней загрузки полностью не проверены. Независимого аудита нет.

Нужны чистый VPS с публичным IPv4, доступом SSH и правами root/sudo, а также Linux-клиент с sudo, интернетом и локальной консолью. В панели провайдера разреши входящий UDP 51820 и используемый SSH-порт (обычно TCP 22). Не отключай SSH и не очищай firewall целиком. Если VPS используется для других задач, сначала сделай резервную копию.

- VPN-интерфейс: wg0; сервер: 10.77.0.1/24; клиенты: 10.77.0.2–254.
- Порт VPN: UDP 51820; DNS клиента: Quad9 (9.9.9.9).
- Интернет через VPN: IPv4. IPv6 направляется в туннель, но сервер его не маршрутизирует.
- Режим общесистемный: все пользователи Linux используют один VPN. Kill switch блокирует также доступ к локальной сети и пересылаемый трафик.
- Приватные ключи хранятся на своих устройствах; PSK передаётся по SSH. Не отправляй конфигурации с ключами в чат или GitHub.

Обозначения: команды VPS выполняются на сервере; команды клиента — на Raspberry Pi или другом Linux-компьютере. SERVER_IP ниже заменяется реальным IPv4 VPS. Пароли вводятся в терминале, а не в команды.

## 2. Установка сервера с нуля

При необходимости переустанови ОС через панель провайдера (это удаляет данные VPS). Запиши IP, SSH-логин и пароль/ключ. С компьютера подключись:

~~~bash
ssh root@SERVER_IP
~~~

Если root не используется, подставь реальный логин с sudo. При переустановке VPS с тем же IP SSH может предупредить о смене ключа. Через доверенную консоль провайдера узнай новый отпечаток:

~~~bash
sudo ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
~~~

На устройстве, с которого подключаешься, удали только старую запись для этого IP, затем подключись снова и сравни отпечаток:

~~~bash
ssh-keygen -R SERVER_IP
ssh root@SERVER_IP
~~~

На VPS выполни последовательно (при ошибке остановись):

~~~bash
sudo apt update
sudo apt install -y git
cd ~
git clone https://github.com/alex19791/wireguard-minimal.git
cd wireguard-minimal
sudo bash setup-server.sh
~~~

Перед запуском проверь исходники полученной версии. При наличии обновлений ОС можно выполнить sudo apt upgrade и перезагрузиться до настройки.

Установщик определяет внешний интерфейс, устанавливает пакеты Ubuntu/Debian, создаёт ключи, настраивает IPv4 forwarding, NAT и автозапуск, экспортирует публичный ключ и устанавливает серверный менеджер и регистрацию клиентов. Существующий wg0.conf не перезаписывается. Полного автоматического отката при ошибке нет.

Успех: сообщение Server ready. Проверка:

~~~bash
sudo systemctl is-active wg-quick@wg0
sudo systemctl is-enabled wg-quick@wg0
sudo wg show
sudo wg-manager
~~~

Ожидаются active, enabled, интерфейс wg0 и порт 51820. До регистрации клиента список peers пуст. В менеджере 0 — выход.

## 3. Установка Linux-клиента

Работай с локальной клавиатуры и монитора: kill switch может оборвать SSH к клиенту. На уже настроенном клиенте сначала прочитай раздел 6.

~~~bash
sudo apt update
sudo apt install -y git
cd ~
git clone https://github.com/alex19791/wireguard-minimal.git
cd wireguard-minimal
bash setup-linux.sh
~~~

Если репозиторий уже существует, вместо git clone зайди в него и выполни git pull --ff-only. Клиентский установщик запускается без sudo; он сам запросит повышение прав.

Запросы программы:

- Server public IPv4 address: внешний IPv4 VPS, без порта.
- SSH username [root]: Enter для root либо укажи действительный логин с sudo.
- Client number (2-254) [2]: для первого клиента Enter, для второго 3, для третьего 4. Номер должен быть свободным.
- Пароль sudo — пароль текущего Linux-пользователя; SSH password — пароль VPS. Ввод пароля не отображается.
- При запросе доверия SSH сверяй отпечаток сервера. После переустановки с прежним IP используй процедуру из раздела 2 на Raspberry Pi тоже.
- Install persistent kill switch now? [y/N]: y, затем YES для подтверждения. Без kill switch при падении туннеля возможен прямой интернет.

Скрипт регистрирует клиент через SSH, сохраняет конфигурацию, запускает VPN, проверяет связь с 10.77.0.1, включает автозапуск и по выбору устанавливает защиту. Успех: Linux client ready. Второй Linux-клиент устанавливается тем же способом с другим номером. На одном устройстве поддерживается один общесистемный профиль wg0.

## 4. Проверка и ежедневное управление

На клиенте:

~~~bash
sudo wg show
systemctl is-active wg-quick@wg0
systemctl is-enabled wg-quick@wg0
curl -4 https://api.ipify.org
~~~

Ожидаются недавний latest handshake, ненулевые счётчики transfer, active/enabled и внешний IPv4 VPS. Если curl отсутствует, установи sudo apt install -y curl. На https://ipleak.net и https://www.dnsleaktest.com проверь, что домашний IPv4, IPv6 и DNS провайдера не обнаруживаются.

Проверка kill switch (только с локальной консоли):

~~~bash
systemctl is-active wg-killswitch
sudo nft list table inet wg_killswitch
sudo systemctl stop wg-quick@wg0
ping -c 3 -W 2 1.1.1.1
curl -4 --max-time 8 https://api.ipify.org
sudo systemctl start wg-quick@wg0
curl -4 https://api.ipify.org
~~~

При выключенном туннеле ping и curl не должны успешно работать; после запуска интернет должен восстановиться. Перезагрузи клиент (sudo reboot), затем повтори проверку служб, внешнего IP и защиты. При отдельном тесте перезагрузки VPS клиент должен восстановить туннель сам, если IP сервера не изменился. Успешные тесты не гарантируют отсутствие утечки при отказе загрузки firewall.

Команды управления клиентом:

~~~bash
sudo systemctl start wg-quick@wg0
sudo systemctl stop wg-quick@wg0
sudo systemctl restart wg-quick@wg0
sudo systemctl status wg-quick@wg0
~~~

В каталоге ~/wireguard-minimal управление защитой:

~~~bash
sudo bash wg-killswitch.sh status
sudo bash wg-killswitch.sh off
sudo bash wg-killswitch.sh on
~~~

off отключает защиту и её автозапуск, но не сам VPN. Для обычного интернета нужно выполнить off и остановить wg-quick@wg0. on восстанавливает правила и автозапуск. Для постоянного отключения VPN используй sudo systemctl disable --now wg-quick@wg0.

## 5. Серверный менеджер и обновления

На VPS:

~~~bash
sudo wg-manager
~~~

- 1: список клиентов с адресами и публичными ключами.
- 2: время последнего handshake (не абсолютный признак присутствия).
- 3: принятый и переданный трафик с точки зрения сервера; счётчики сбрасываются при пересоздании интерфейса/peer.
- 4: удалить клиента; выбери номер в списке и введи REMOVE. Удаление сохраняется в конфигурации, не требует перезапуска других клиентов.
- 5: состояние сервера; 6: перезапуск с подтверждением RESTART; 0: выход.

Удаление клиента прекращает его доступ, но не удаляет файлы на самом клиенте. Не удаляй рабочий peer ради эксперимента. Перезапуск прерывает VPN-подключения.

Обновление исходников на обоих устройствах:

~~~bash
cd ~/wireguard-minimal
git pull --ff-only
git log -5 --oneline
for f in *.sh; do bash -n "$f" || break; done
~~~

git pull не применяет настройки и не обновляет установленные серверные копии автоматически. После просмотра изменений на VPS:

~~~bash
sudo install -o root -g root -m 700 wg-client-add.sh /usr/local/sbin/wg-client-add
sudo install -o root -g root -m 700 wg-manager.sh /usr/local/sbin/wg-manager
~~~

Не запускай setup-server.sh или setup-linux.sh поверх рабочей конфигурации. Не переустанавливай kill switch без необходимости. Если обновление меняет формат конфигурации или правила firewall, следуй отдельной инструкции миграции. Не используй curl | bash.

Файлы проекта: setup-server.sh и setup-linux.sh — основные установщики; wg-install.sh — сервер; wg-client-add.sh — регистрация; wg-client-setup.sh — клиент; wg-killswitch.sh — защита; wg-manager.sh — управление; reset-linux.sh — очистка клиента.

## 6. Повторная установка и устранение проблем

Для очистки клиента перед заменой VPS, пока интернет ещё работает:

~~~bash
cd ~/wireguard-minimal
git pull --ff-only
sudo bash reset-linux.sh
~~~

Введи RESET. Скрипт удаляет wg0.conf с приватным ключом и PSK, наши правила и службу kill switch, отключает автозапуск VPN. Пакеты, Git и другие настройки сохраняются. После этого проверь обычный интернет. Старый peer на VPS не удаляется автоматически; если сервер остаётся, удали его через менеджер или выбери новый свободный номер.

Если VPS уже переустановлен и интернет на клиенте не работает, с локальной консоли:

~~~bash
cd ~/wireguard-minimal
sudo bash wg-killswitch.sh off
sudo systemctl disable --now wg-quick@wg0
ping -c 3 1.1.1.1
getent hosts github.com
~~~

Если wg0 поднят вручную и ещё существует, выполни sudo wg-quick down wg0. Затем получи reset-linux.sh через git pull и выполни очистку. Проверь новый SSH-отпечаток и повтори установку. Не отключай защиту, если не готов к выходу через домашний IP.

GitHub просит пароль/404: репозиторий публичный, пароль GitHub не нужен. Скопируй точный адрес из Code > HTTPS. Проверка:

~~~bash
GIT_TERMINAL_PROMPT=0 git ls-remote https://github.com/alex19791/wireguard-minimal.git HEAD
curl -4 -sL -o /dev/null -w '%{http_code}\n' https://github.com/alex19791/wireguard-minimal
~~~

Ожидаются хеш и HEAD, HTTP 200. Проверь также публичный git/git. Ошибка 404 не связана с лицензией. Если скрипт начинается с даты, вероятно, вместо него скачан журнал wget (-o вместо -O) или HTML. Используй git clone/pull, head -n 5 и bash -n; файл должен начинаться с #!/bin/bash.

SSH не пускает: сначала обычный ssh root@SERVER_IP (или нужный логин). При смене host key — раздел 2. Connection refused/timeout: проверь VPS и firewall провайдера. Permission denied: логин, пароль или политика SSH. Не отключай проверку ключа.

Ошибка этапа 6 (регистрация): на VPS проверь sudo head -n 5 /usr/local/sbin/wg-client-add и sudo bash -n /usr/local/sbin/wg-client-add. При неверном файле обнови установленную копию по разделу 5. При повторном запуске проверь свободен ли номер клиента. Если регистрация прошла, но настройка клиента прервалась, удали только незавершённый peer через менеджер перед повторной попыткой.

Нет handshake/интернета: на VPS проверь sudo wg show, sysctl net.ipv4.ip_forward (должно быть 1), UDP 51820 и внешний firewall. На клиенте проверь sudo wg show и ping -I wg0 -c 3 10.77.0.1. Для ошибок запуска используй sudo journalctl -u wg-quick@wg0 -n 50 --no-pager и sudo journalctl -u wg-killswitch -n 50 --no-pager. Не публикуй приватные ключи или PSK из логов/конфигураций.

## 7. Проверка кода и границы безопасности

ShellCheck — статический анализ Bash: ищет типичные ошибки, некорректные кавычки, обращения к переменным, проблемные конструкции; скрипты не исполняются. bash -n проверяет синтаксис. Ни одна из этих проверок не является аудитом безопасности.

~~~bash
sudo apt install -y shellcheck
cd ~/wireguard-minimal
shellcheck *.sh
~~~

Полезные ссылки: https://www.shellcheck.net/ и https://www.wireguard.com/.

На дату инструкции ShellCheck для всего комплекта ещё не запускался. Повторная установка и штатная работа подтверждены пользователем; полноценный аудит, матрица ОС, все сценарии отказа и автоматические тесты ещё не завершены. Не считай включённый kill switch абсолютной гарантией: при ошибке загрузки правил firewall возможен прямой трафик. В текущей реализации разрешены loopback, wg0, UDP к VPN endpoint и DHCPv4. Это не полноценный firewall VPS. Доступ SSH и другие серверные сервисы защищаются отдельно.
