<p align="center">
  <img src="docs/screenshots/logo.png" width="128" height="128" alt="AI Kill Switch">
</p>

<h1 align="center">AI Kill Switch</h1>

<p align="center">
  Claude, ChatGPT и Codex не увидят ваш настоящий IP, даже если VPN упал.<br>
  Kill switch для Mac и пульт для AI-процессов в строке меню.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-111?style=flat-square&logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/chip-Apple%20silicon-111?style=flat-square" alt="Apple silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-111?style=flat-square" alt="MIT License"></a>
</p>

<p align="center">
  <a href="#установка">Установка</a> · <a href="#как-это-работает">Как это работает</a> · <a href="docs/MANUAL.md">Документация</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/popover-dark.png">
    <img src="docs/screenshots/popover-light.png" width="360" alt="Окно AI Kill Switch">
  </picture>
</p>

## Зачем

VPN-клиенты отключаются: обрыв сети, смена сервера, сон Mac, обновление приложения. В эти секунды Claude Code, Codex, ChatGPT и их фоновые помощники успевают сходить в сеть с вашего настоящего IP. Галочки «kill switch» в самих клиентах на macOS этого не гарантируют.

AI Kill Switch закрывает эту дыру на уровне системы и заодно следит, чтобы после работы не оставалось AI-процессов, которые сами ходят в интернет.

- **Защита в ядре:** без VPN программы не выходят в интернет, пока VPN не вернётся. Работает, даже если VPN-клиент закрыт или упал.
- **Видно всё:** какие AI-процессы живы, сколько памяти держат и идёт ли их трафик через VPN.
- **Одна кнопка:** Turn Off All закрывает Claude Desktop, ChatGPT, Orca, OpenCode, Cursor и фоновые службы агентов, сессии сохраняются.
- **Проверки:** утечки IPv6, UDP и DNS, страна выхода глазами Cloudflare, обычных сайтов и Google, маршруты AI-доменов в конфиге INCY и OneXray.
- **Обновляется сам:** раз в день проверяет новую версию, ставит по кнопке с проверкой подписи.
- **Агент не снимет защиту сам:** выключение и пауза только с Touch ID.
- Без телеметрии, всё хранится на вашем Mac.

## Установка

```bash
curl -fsSL https://github.com/mchibisov/ai-kill-switch/releases/latest/download/install.sh | bash
```

Или через Homebrew:

```bash
brew tap mchibisov/tap && brew trust mchibisov/tap
brew install --cask --appdir=/Applications ai-kill-switch
```

Homebrew 7 и новее просит один раз явно доверять стороннему tap (`brew trust`).

Установщик проверяет контрольную сумму и подпись, кладёт приложение в `/Applications` («Программы») и открывает его. Gatekeeper ничего не спрашивает. Дальше:

1. Щит в строке меню → **Install Kill Switch…** → пароль администратора.
2. 3 минуты пробного режима: проверьте, что сайты открываются, и нажмите **Keep Protection**. Не нажали: защита выключится сама.
3. Пользуетесь Happ, INCY или OneXray из App Store: **Settings → VPN → Subscription**, вставьте ссылку подписки.

**Или скачайте** [AIKillSwitch.zip](https://github.com/mchibisov/ai-kill-switch/releases/latest/download/AIKillSwitch.zip), распакуйте и переместите приложение в `/Applications`. Приложение не нотаризовано Apple: при скачивании браузером macOS попросит Системные настройки → Конфиденциальность и безопасность → **Всё равно открыть**.

**Или соберите сами** (нужны только Command Line Tools: `xcode-select --install`):

```bash
git clone https://github.com/mchibisov/ai-kill-switch.git && cd ai-kill-switch && app/build.sh
```

Если у вас есть копия в `/Library`, используйте установщик из релиза для [переноса в «Программы»](docs/MANUAL.md#переход-с-копии-из-library).

## Требования

- Mac на Apple silicon, macOS 14 или новее.
- Command Line Tools (`xcode-select --install`): для проверок нужен Python.
- VPN-клиент на Xray:

| Клиент | Защита | Проверка маршрутов AI |
|---|---|---|
| Happ (App Store) | да, с подпиской | страна выхода |
| INCY (App Store) | да, подписка для пинга серверов | да |
| OneXray (App Store) | да, подписка для пинга серверов | да |
| OneXraySE | да | да |

## Как это работает

Приложение ставит правила во встроенный firewall macOS (pf). Программам вашего пользователя разрешено выходить только через туннель VPN, в локальную сеть (AirDrop, принтер, раздача с iPhone), к серверам вашего VPN и на российские адреса (это можно запретить). Всё остальное блокируется сразу. Claude, OpenAI и Google не входят ни в одно из исключений, поэтому без VPN недоступны вовсе.

Служба проверяет правила каждые 15 секунд и возвращает их после сна или сбоя. Серверы подписки, российские сети и исключения обновляются сами.

Что меняется в системе: `/usr/local/bin/ks`, настройки в `/etc/ks/`, служба `/Library/LaunchDaemons/local.ks.guard.plist`, правило sudo без пароля только для безопасных команд (`/etc/sudoers.d/ks`) и Touch ID для sudo (`/etc/pam.d/sudo_local`). Удалить всё: `sudo ks uninstall`.

## Ограничения

- Не делает вас анонимным: сервисы знают ваш аккаунт и оплату.
- Не ограничивает программы, работающие от root.
- Без VPN системный DNS идёт к провайдеру: он видит имена сайтов, сами сайты ваш IP не получают.
- Apple не поддерживает pf как публичный API: после крупного обновления macOS проверьте защиту командой `ks test`.

Подробно про значки, кнопки и настройки: [docs/MANUAL.md](docs/MANUAL.md). Та же документация открывается в приложении: меню «…» → Documentation.

## Лицензия

[MIT](LICENSE)
