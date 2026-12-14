# Agent Studio

iOS-приложение — стриминговый чат с агентом, который работает с файловой средой («студия»)
и с JavaScriptCore.

## Что внутри

- **Чат** — история сообщений, потоковый вывод ответа, вызовы инструментов и подсчёт токенов.
- **Файлы** — workspace в Application Support: создание, удаление, чтение и запись файлов и папок.
- **Превью** — `WKWebView` для `index.html` или собранного бандла `dist/index.html`.
- **Провайдер** — Base URL, API-ключ (Keychain) и модель; кнопка загрузки списка моделей.
- **JSC** — инструмент `run_js` выполняет JavaScript в JavaScriptCore; из JS доступен объект `fs`
  (`read`, `write`, `list`, `mkdir`, `remove`, `exists`). Ключи провайдеров в JSC не передаются.
- **Python** — инструмент `run_python` выполняет Python 3 через Pyodide (WASM) внутри `WKWebView`;
  интерпретатор скачивается с CDN при первом запуске, код изолирован и не имеет доступа к файлам workspace.
- **Сборка** — инструмент `build_app` собирает статический бандл: локальные скрипты и стили
  встраиваются в `dist/index.html`, ресурсы копируются в `dist/assets/`. Если рядом с `package.json`
  есть `src/index.jsx` (и там указан `react`), бандл собирается как однофайловое React-приложение
  (React, ReactDOM и Babel загружаются с CDN).

## Инструменты агента

`read_file`, `write_file`, `edit_lines`, `delete_file`, `mkdir`, `list_dir`, `search_files`,
`web_search`, `web_fetch`, `run_js`, `run_python`, `build_app`, `run_command`.

## Сборка

Workflow **Build unsigned IPA** (`.github/workflows/ios-build.yml`) запускается на push в `main`
и `arena/**` или вручную кнопкой **Run workflow** на вкладке Actions.

На `macos-15` проект генерируется XcodeGen, собирается Release-архив без подписи и упаковывается
в `AgentStudio-unsigned.ipa` (артефакт `AgentStudio-unsigned-ipa`). Лог сборки — артефакт `build-log`.

## Установка

1. Скачать `AgentStudio-unsigned.ipa` из артефактов запуска.
2. Открыть в Sideloadly, выбрать файл, указать Apple ID и установить.
3. В настройках iPhone разрешить запуск приложения (Trust).

Проект собирается без Team ID — для установки через Sideloadly достаточно личного Apple ID.
