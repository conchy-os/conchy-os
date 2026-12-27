# Новости rolling-релиза Conchy OS

[Conchy OS](../README.md) · [Менеджер обновлений](https://github.com/conchy-os/conchy-pkg) · [Пример объявления](2026-12-09-rolling-news-launch.md)

Выполните `conchy-update --news`, чтобы прочитать объявления до установки пакетов. Для обработки скриптом добавьте `--json`.

В Conchy Shell непрочитанные новости доступны в меню `;pkg`.

## Формат файла

Имя файла: `YYYY-MM-DD-short-slug.md`.

```markdown
---
title: Краткий заголовок изменения
date: 2026-12-09
requires_action: false
---

Описание изменения и, если `requires_action: true`, точные шаги,
которые пользователь должен выполнить до или после обновления.
```

## Поля frontmatter

- `title` — заголовок новости (обязательно).
- `date` — дата публикации в формате `YYYY-MM-DD` (обязательно).
- `requires_action` — `true` или `false` (по умолчанию `false`).
  Если `true`, `conchy-update` останавливает обновление до явного подтверждения
  прочтения (`conchy-update --ack-news <id>` или подтверждение в интерактивном режиме / `;pkg`).
