# Публикация svgoshnik на GitHub — инструкция для Yongsu

Репозиторий: **goyongsu/svgoshnik**. Версия: **0.9.0 Beta**. Тег: **v0.9.0-beta**. Лицензия собственного кода: MIT.

## Первый раз: загрузка проекта

1. Распакуй `svgoshnik-github-0.9.0-beta.zip`. Внутри папка svgoshnik, в ней README.md, SVGoshnik.xcodeproj, Build.command, LICENSE, docs и скрытая папка .github.
2. Установи [GitHub Desktop](https://desktop.github.com/) и войди в аккаунт goyongsu.
3. Открой Терминал, напиши `cd ` с пробелом, перетащи внутреннюю папку svgoshnik, Enter. Выполни:

   ```bash
   git init -b main
   ```

4. GitHub Desktop → **File → Add Local Repository…** → выбери эту папку.
5. На вкладке Changes проверь файлы. Убедись, что в списке нет персональных ключей API, локальной библиотеки, build/, DerivedData/ и node_modules/. Включены README, LICENSE, .github/workflows и docs.
6. В Summary введи `Initial release: svgoshnik 0.9.0 beta`, нажми **Commit to main**.
7. Нажми **Publish repository**, имя `svgoshnik`, владелец goyongsu. Для публичного проекта сними **Keep this code private** после проверки состава. Нажми Publish.
8. Открой [github.com/goyongsu/svgoshnik](https://github.com/goyongsu/svgoshnik) и проверь README, анимацию, LICENSE, папку docs.

Если репозиторий с таким именем уже существует, не создавай новый и не перезаписывай его историю: клонируй через GitHub Desktop, скопируй новые файлы поверх рабочей копии без папки .git, проверь изменения, Commit → Push.

## Опубликуй сайт (GitHub Pages)

1. В репозитории открой **Settings → Pages**.
2. Source: **Deploy from a branch**; Branch: **main**; Folder: **/docs**; Save.
3. Дождись зелёного статуса Pages в Actions. Сайт: https://goyongsu.github.io/svgoshnik/
4. В правой части главной страницы репозитория (About → шестерёнка) укажи Website: https://goyongsu.github.io/svgoshnik/ и описание:

   `Native macOS SVG optimizer and icon library. Powered by SVGO. Independent open-source beta.`

   Topics: svg, svgo, macos, swiftui, svg-optimizer, icons, design-tools.

Сайт полностью статический: сборка сайта, хостинг стороннего сервиса и npm не нужны. Демо MP4, GIF и архив исходников включены в docs/assets. При обновлении архива и версии поправь ссылки и текст сайта.

## Собери релиз

В репозитории включён workflow **Build macOS**. После push в main он запустится автоматически. Или Actions → Build macOS → Run workflow → main → Run workflow. Дождись успешного выполнения всех шагов. Внизу страницы запуска будет артефакт **svgoshnik-macOS-universal**. Скачай его и распакуй внешний ZIP: внутри `svgoshnik-0.9.0-macOS-universal.zip`. Внутри universal ZIP должны быть svgoshnik.app и BEFORE-INSTALLING.txt. Проверь запуск и внешний вид на Mac; по возможности тестируй и Intel, и Apple Silicon. Для актуального нативного оформления CI собирается с macOS 26 SDK или новее.

Альтернатива: на своём Mac в папке проекта выполни `bash Scripts/build.sh`. Архив появится в build/. Локальную сборку только для своего Mac можно делать с `bash Build.command`.

Проверка SHA-256 по желанию:

```bash
shasum -a 256 svgoshnik-0.9.0-macOS-universal.zip
```

Это ad-hoc signed, не Developer ID / notarized. Не обещай запуск без предупреждений Gatekeeper на чужих Mac. Рекомендованный способ установки — локальная сборка из исходников. Не выкладывай бинарник, если сборка или тесты не прошли.

## Создай beta-релиз

1. На странице репозитория → Releases → **Draft a new release**.
2. Choose a tag → `v0.9.0-beta` → Create new tag, Target: main (проверь нужный commit).
3. Release title: `svgoshnik 0.9.0 Beta`.
4. Скопируй описание ниже. Прикрепи отдельный архив `svgoshnik-0.9.0-beta-source.zip` из docs/assets. Готовый universal ZIP прикрепляй только после успешной сборки и проверки.
5. Отметь **Set as a pre-release**. Нажми **Publish release**. Убедись, что файлы доступны и страница обозначена Pre-release.

### Текст первого релиза

**svgoshnik 0.9.0 Beta**

Нативный оптимизатор и библиотека SVG для macOS 14+. Встроен SVGO 4.1.0: пакетная оптимизация, справка и разрешение конфликтов параметров, сохранение профилей. Коллекции и цветные теги, полноэкранный просмотр, светлая и тёмная темы, проверка обновлений движка, необязательный поиск Noun Project.

Независимый open-source beta-проект. Не является официальным приложением SVGO, SVGOMG, Noun Project или Apple. Использует открытые компоненты; собственный код — MIT.

Рекомендуем локальную сборку из исходников: [инструкция](https://goyongsu.github.io/svgoshnik/install.html). Сохраняйте оригиналы SVG и проверяйте результаты. Если прикреплён готовый .app, он не нотариально заверен Apple и может вызвать предупреждение macOS.

## Следующий релиз

Обнови MARKETING_VERSION и CURRENT_PROJECT_VERSION в Xcode, CHANGELOG, имена ZIP в Scripts/build.sh и .github/workflows, тексты и ссылки README/docs, демо при изменении интерфейса. Пересобери исходный ZIP без встроенного сайта (чтобы не вкладывать архив в самого себя), замени docs/assets/archive. Commit → Push → дождись Actions → протестируй → создай новый тег и релиз. Не редактируй историю опубликованных тегов.

Справка: [GitHub Desktop](https://docs.github.com/en/desktop/adding-and-cloning-repositories/adding-a-repository-from-your-local-computer-to-github-desktop) · [GitHub Pages](https://docs.github.com/en/pages/getting-started-with-github-pages/configuring-a-publishing-source-for-your-github-pages-site) · [Releases](https://docs.github.com/en/repositories/releasing-projects-on-github/managing-releases-in-a-repository).
