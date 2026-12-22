# Питание

Отдельное Android-приложение для питания, веса и семейного учёта блюд. Не требует браслета. Поддерживает весы Xiaomi Mi Body Composition Scale 2, рецепты, дневник питания, QR-обмен и семейную связь через домашний Wi-Fi.

**[Скачать актуальный подписанный APK](https://github.com/ivan-s-2001/nutrition-android/releases/latest)**

Выберите файл `OpenMemeBand-Nutrition-*.apk`. Android 10 и новее. Установите его отдельно от OpenMemeBand: пакет `app.falseheat.openmemeband.nutrition` хранит собственный локальный профиль и дневник.

## Как обновляется

Единственный источник приложения — [ivan-s-2001/openmemeband](https://github.com/ivan-s-2001/openmemeband), ветка `main`. Там собираются и подписываются обе версии. Этот репозиторий не хранит вторую копию приложения и не содержит ключей подписи.

GitHub Actions каждые 10 минут проверяет последний опубликованный upstream-релиз, сверяет пакет, версию, размер, SHA-256 и подпись APK. Если появился более новый выпуск питания, сюда публикуется **тот же APK, байт в байт**, без повторной сборки и переподписания. Проверку можно запустить вручную через [Actions](https://github.com/ivan-s-2001/nutrition-android/actions).

- `update.json` — зеркало metadata с URL этого репозитория.
- `upstream-update.json` — исходная metadata из OpenMemeBand.
- `SHA256SUMS` — контрольные суммы файлов.

Автообновление установленного APK работает через его встроенный канал OpenMemeBand. Этот репозиторий предоставляет ту же актуальную версию отдельной ссылкой.

## Лицензия

MIT, исходный проект [OpenMemeBand](https://github.com/TouchTechClub/openmemeband). См. [LICENSE](LICENSE).
