# Лабораторная работа № 6. Tarantool

Шатохин Лев Сергеевич

Портал мастерской совместного пользования хранит список участников и инструментов. Вторая часть добавляет учёт выдач и REST API.

## Запуск

Нужен Docker с плагином Compose. Обе части используют `tarantool/tarantool:2.11.5`. В образе есть `net.box`, `http.client` и `http.server`. Скрипт проверки использует Python 3.10 или новее и его стандартную библиотеку. [Документация образа Tarantool](https://github.com/tarantool/docker#included-modules)

В каталоге `hw6` запустите сервисы и сетевого клиента.

```sh
docker compose up -d --wait
docker compose ps
docker compose exec -T part1 tarantool /opt/lab/part1/client.lua demo
```

Первый экземпляр доступен по IPROTO на `127.0.0.1:3306`, REST API второй части доступен на `http://127.0.0.1:8086`. Клиент внутри контейнера обращается к порту `3301`. Оба сервиса используют отдельные именованные тома. Команда `docker compose down` останавливает сервисы и сохраняет данные в томах.

## Часть 1. Сетевой клиент Tarantool

`part1/server.lua` запускает экземпляр и создаёт два пространства `memtx` с типизированными полями и первичными индексами по `id`. Пользователь `workshop_client` получает права чтения и записи на эти пространства и право вызова функции валидации. Учебный пароль по умолчанию `workshop_demo`. Имя и пароль задаются через `TARANTOOL_USER` и `TARANTOOL_PASSWORD` при первом запуске с пустым томом.

Клиент `part1/client.lua` подключается к запущенному экземпляру через `net.box`. Команда `demo` добавляет 5 участников и 5 инструментов, затем выполняет создание, чтение по первичному ключу, изменение и удаление временной записи. Серверная функция `create_tool_checked` проверяет название инструмента и разрешает срок выдачи от 1 до 14 дней. Клиент показывает успешный вызов и проверяет, что отклонённые вызовы оставляют данные в прежнем состоянии.

Для ручной проверки сравните вывод `state` до и после перезапуска.

```sh
docker compose exec -T part1 tarantool /opt/lab/part1/client.lua state
docker compose restart part1
docker compose up -d --wait part1
docker compose exec -T part1 tarantool /opt/lab/part1/client.lua state
```

## Часть 2. REST API мастерской

| Space | Движок | Поля | Вторичные индексы |
| --- | --- | --- | --- |
| `members` | `memtx` | `id: unsigned`, `name: string` | |
| `tools` | `memtx` | `id: unsigned`, `name: string`, `category: string`, `loan_days: unsigned` | `by_category (category, id)` |
| `loans` | `vinyl` | `id: unsigned`, `member_id: unsigned`, `tool_id: unsigned`, `days: unsigned` | `by_member (member_id, id)`, `by_tool (tool_id, id)` |

Первичный индекс каждого пространства построен по `id`. Записи `loans` ссылаются на участника и инструмент. Фильтр по категории использует составной индекс инструментов. Индекс по участнику обслуживает список его выдач, а индекс по инструменту используется при проверке ссылок и ограничений срока.

| Файл | Назначение |
| --- | --- |
| `part2/init.lua` | Настройка экземпляра, вызов инициализации и запуск HTTP-сервера |
| `part2/schema.lua` | Форматы пространств, движки и индексы |
| `part2/logic.lua` | Операции с данными, проверка параметров, ссылок и правил выдачи |
| `part2/api.lua` | REST-маршруты, разбор JSON и ответы HTTP |
| `part2/seed.lua` | Автоматическая загрузка 8 участников, 10 инструментов и 6 выдач |

Срок выдачи должен быть положительным и укладываться в лимит инструмента. Участника или инструмент с выдачами удалить нельзя. Лимит инструмента нельзя уменьшить до значения, которое нарушает правила уже сохранённой выдачи. После завершения начальной загрузки приложение сохраняет отметку о загрузке, поэтому повторный запуск сохраняет изменения и удаления.

| Метод и маршрут | Результат |
| --- | --- |
| `GET /health`, `GET /schema` | Готовность сервиса, пространства и индексы |
| `GET /members`, `GET /tools`, `GET /loans` | Списки с параметром `limit`. `GET /tools` также принимает `category` |
| `POST /members`, `POST /tools`, `POST /loans` | Создание записи (`201`) |
| `GET /members/{id}`, `GET /tools/{id}`, `GET /loans/{id}` | Чтение записи (`200`) |
| `PUT /members/{id}`, `PUT /tools/{id}`, `PUT /loans/{id}` | Замена полей записи (`200`) |
| `DELETE /members/{id}`, `DELETE /tools/{id}`, `DELETE /loans/{id}` | Удаление записи (`204`) |
| `GET /members/{id}/loans` | Выдачи участника с данными инструментов и параметром `limit` |

Параметр `limit` принимает значения от 1 до 100, по умолчанию 20. Ответы содержат JSON. При успешном удалении тело пустое. Ошибки возвращают `400` для неверных данных, `404` для отсутствующих записей и `409` для конфликтов.

### Примеры запросов curl из PowerShell

Для ручных снимков терминала запустите REST-сервис и демонстрацию из каталога `hw6`.

```powershell
docker compose up -d --wait part2
powershell.exe -NoProfile -File .\scripts\capture_curl.ps1 -Interactive
```

Скрипт показывает команды `curl.exe`, коды HTTP и тела ответов прямо в текущем терминале. После каждой группы сделайте снимок и нажмите Enter, чтобы перейти к следующей. Интерактивный режим работает без записи протоколов и PNG.

В Windows PowerShell 5.1 `curl` по умолчанию является псевдонимом `Invoke-WebRequest`, у которого параметр `-Headers` принимает словарь. Запись `curl.exe` запускает утилиту curl. Адрес указывайте в виде `http://127.0.0.1:8086`, без обратных слешей.

Команды работают в Windows PowerShell 5.1 и PowerShell 7. Параметр `--data-binary '@-'` читает JSON из конвейера и сохраняет кавычки, а `-i` выводит строку состояния HTTP, заголовки и тело. Для демонстрации используйте свободные ID `901` и `902`.

```powershell
$api = 'http://127.0.0.1:8086'

# CRUD участника
'{"id":901,"name":"Alex"}' | curl.exe -isS -H 'Content-Type: application/json' --data-binary '@-' "$api/members"
curl.exe -isS "$api/members/901"
'{"name":"Alex Morgan"}' | curl.exe -isS -X PUT -H 'Content-Type: application/json' --data-binary '@-' "$api/members/901"
curl.exe -isS -X DELETE "$api/members/901"
curl.exe -isS "$api/members/901"

# CRUD инструмента
'{"id":902,"name":"Drill","category":"woodworking","loan_days":7}' | curl.exe -isS -H 'Content-Type: application/json' --data-binary '@-' "$api/tools"
curl.exe -isS "$api/tools/902"
'{"name":"Bench drill","category":"woodworking","loan_days":5}' | curl.exe -isS -X PUT -H 'Content-Type: application/json' --data-binary '@-' "$api/tools/902"
curl.exe -isS -X DELETE "$api/tools/902"
curl.exe -isS "$api/tools/902"

# Фильтр, связанные данные и ошибки
curl.exe -isS "$api/tools?category=woodworking&limit=2"
curl.exe -isS "$api/members/1/loans?limit=2"
'{"id":903}' | curl.exe -isS -H 'Content-Type: application/json' --data-binary '@-' "$api/members"
'{"id":904,"member_id":1,"tool_id":101,"days":15}' | curl.exe -isS -H 'Content-Type: application/json' --data-binary '@-' "$api/loans"
'{"id":1}' | curl.exe -isS -H 'Content-Type: application/json' --data-binary '@-' "$api/members"
```

Ранее записанные протоколы и изображения находятся в [screenshots/powershell](screenshots/powershell/). Для автоматической записи протоколов запустите скрипт без `-Interactive`. Pillow нужен только для построения PNG.

```powershell
powershell.exe -NoProfile -File scripts/capture_curl.ps1
python scripts/render_screenshots.py
```

### Примеры запросов curl из Bash

Команды приведены для Bash. `-i` выводит код ответа, заголовки и тело.

```bash
api=http://127.0.0.1:8086

# CRUD участника
curl -isS -H 'Content-Type: application/json' -d '{"id":901,"name":"Alex"}' "$api/members"
curl -isS "$api/members/901"
curl -isS -X PUT -H 'Content-Type: application/json' -d '{"name":"Alex Morgan"}' "$api/members/901"
curl -isS -X DELETE "$api/members/901"

# CRUD инструмента
curl -isS -H 'Content-Type: application/json' -d '{"id":902,"name":"Drill","category":"woodworking","loan_days":7}' "$api/tools"
curl -isS "$api/tools/902"
curl -isS -X PUT -H 'Content-Type: application/json' -d '{"name":"Bench drill","category":"woodworking","loan_days":5}' "$api/tools/902"
curl -isS -X DELETE "$api/tools/902"

# Фильтр, связанные данные и ошибки
curl -isS "$api/tools?category=woodworking&limit=2"
curl -isS "$api/members/1/loans?limit=2"
curl -isS -H 'Content-Type: application/json' -d '{"id":903}' "$api/members"
curl -isS -H 'Content-Type: application/json' -d '{"id":904,"member_id":1,"tool_id":101,"days":15}' "$api/loans"
curl -isS -X DELETE "$api/members/1"
curl -isS "$api/tools/902"
```

## Проверка и скриншоты

```sh
python scripts/capture_evidence.py
```

Скрипт выполняет операции на работающих экземплярах, проверяет ответы и перезапускает оба сервиса. Во второй части он создаёт записи на `memtx` и `vinyl`, сравнивает их после перезапуска и удаляет временные записи. Исходные протоколы и PNG в каталоге `screenshots` показывают сетевое подключение, схему, CRUD, фильтрацию, связанные данные, отклонённые запросы и сохранность данных. Скриншоты сформированы из фактических консольных протоколов. Для повторного построения PNG с установленным Pillow выполните `python scripts/render_screenshots.py`.

Если Docker Desktop использует отдельный контекст, добавьте `--context desktop-linux` после `docker`. Скрипту проверки в этом случае передайте `--docker-context desktop-linux`.
