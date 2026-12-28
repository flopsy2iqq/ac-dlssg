<div align="center">

<img src="docs/logo/ac-dlssg-banner.png" alt="ac-dlssg: генерация кадров DLSS для Assetto Corsa" width="100%">

[![English](https://img.shields.io/badge/English-1F1F24?style=for-the-badge)](README.md) [![Русский](https://img.shields.io/badge/Русский-1F1F24?style=for-the-badge)](README.ru.md) [![Сайт](https://img.shields.io/badge/Сайт-E10600?style=for-the-badge&logo=githubpages&logoColor=white)](https://flopsy2iqq.github.io/ac-dlssg/ru/) [![Установка](https://img.shields.io/badge/Установка-E10600?style=for-the-badge&logo=windows&logoColor=white)](docs/INSTALL.ru.md) [![Nexus Mods](https://img.shields.io/badge/Nexus_Mods-D98F40?style=for-the-badge)](https://www.nexusmods.com/assettocorsa/mods/124) [![OverTake](https://img.shields.io/badge/OverTake-7B2FBE?style=for-the-badge)](https://www.overtake.gg/downloads/ac-dlssg-dlss-frame-generation-for-assetto-corsa-csp.87821/) [![Поддержать на Ko-fi](https://img.shields.io/badge/Поддержать-Ko--fi-FF5E5B?style=for-the-badge&logo=ko-fi&logoColor=white)](https://ko-fi.com/flopsy2iq) [![Поддержать на Patreon](https://img.shields.io/badge/Patreon-FF424D?style=for-the-badge&logo=patreon&logoColor=white)](https://www.patreon.com/c/flopsy2iq)

[![Release](https://img.shields.io/github/v/release/flopsy2iqq/ac-dlssg?color=E10600)](https://github.com/flopsy2iqq/ac-dlssg/releases/latest) [![Downloads](https://img.shields.io/github/downloads/flopsy2iqq/ac-dlssg/total?color=E10600)](https://github.com/flopsy2iqq/ac-dlssg/releases) [![Build](https://github.com/flopsy2iqq/ac-dlssg/actions/workflows/build.yml/badge.svg)](https://github.com/flopsy2iqq/ac-dlssg/actions/workflows/build.yml) ![NVIDIA RTX 20 | 30 | 40 | 50](https://img.shields.io/badge/NVIDIA-RTX%2020%20%7C%2030%20%7C%2040%20%7C%2050-76B900?logo=nvidia&logoColor=white) [![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-blue)](LICENSE)

Генерация кадров NVIDIA DLSS Frame Generation (DLSS-G 2X, 3X и 4X) для **Assetto Corsa** с **Custom Shaders Patch**.

[![NVIDIA RTX: ac-dlssg](https://img.shields.io/badge/NVIDIA_RTX-ac--dlssg-76B900?style=for-the-badge&logo=nvidia&logoColor=white)](#nvidia-или-amd) [![AMD Radeon: ac-fsrfg](https://img.shields.io/badge/AMD_Radeon-ac--fsrfg_%28форк%29-ED1C24?style=for-the-badge&logo=amd&logoColor=white)](https://github.com/ghostnappa2345-dot/ac-fsrfg)

</div>

**Версия 1.3.1, генерация кадров в игре работает.** На тестовом ПК FPS вырос вдвое, без гостинга и мыла. Картинки в разделе [Скриншоты](#скриншоты).

Assetto Corsa рисует через DirectX 11. DLSS Frame Generation работает только в DirectX 12 и Vulkan, через NVIDIA Streamline. ac-dlssg соединяет одно с другим:

- Игра по-прежнему рисует через DirectX 11.
- Каждый готовый кадр выводится через цепочку обмена DirectX 12, созданную через Streamline, и DLSS-G вставляет сгенерированный кадр между каждыми двумя настоящими.
- Глубину и векторы движения мост берёт из DLSS-апскейла, который CSP и так выполняет.
- Камеру передаёт маленькое Lua-приложение для CSP, которое ставит установщик.

## NVIDIA или AMD?

<div align="center">

| | NVIDIA GeForce RTX 20, 30, 40, 50 | AMD Radeon RX 6000 и новее |
|:--|:--:|:--:|
| **Мод** | **ac-dlssg**, этот репозиторий | **[ac-fsrfg](https://github.com/ghostnappa2345-dot/ac-fsrfg)**, форк от [ghostnappa2345-dot](https://github.com/ghostnappa2345-dot) |
| **Генерация кадров** | NVIDIA DLSS Frame Generation: 2X, 3X, 4X | AMD FSR frame generation: 2X<br>Intel XeSS frame generation: до 4X (экспериментально) |
| **Ещё нужно** | CSP с DLSS | CSP с DLSS через OptiScaler |
| **Скачать** | [релизы ac-dlssg](https://github.com/flopsy2iqq/ac-dlssg/releases/latest) | [релизы ac-fsrfg](https://github.com/ghostnappa2345-dot/ac-fsrfg/releases/latest) |
| **Видео** | [установка и тест от 4Tash](https://www.youtube.com/watch?v=dXHG9-oGhWk) | [AC FSR FG 0.2.3 от Ghost Nappa Mods](https://youtu.be/GdTu9Mu0TyU) |

</div>

ac-fsrfg переносит мост этого мода на генерацию кадров AMD FidelityFX. Это отдельный проект: его ведёт и поддерживает автор форка, вопросы по нему задавайте в [его репозитории](https://github.com/ghostnappa2345-dot/ac-fsrfg).

## Видео

<div align="center">

<a href="https://www.youtube.com/watch?v=dXHG9-oGhWk"><img src="https://img.youtube.com/vi/dXHG9-oGhWk/maxresdefault.jpg" alt="AC-DLSSG Frame Gen Tutorial and Test for Assetto Corsa (DLSS5), ролик 4Tash" width="100%"></a>

[![Смотреть на YouTube](https://img.shields.io/badge/Смотреть_на-YouTube-FF0000?style=for-the-badge&logo=youtube&logoColor=white)](https://www.youtube.com/watch?v=dXHG9-oGhWk)

Установка по шагам и проверка в игре, ролик [4Tash](https://www.youtube.com/@4Tash).

</div>

## Скриншоты

DLSS-G 2X в Assetto Corsa с CSP:

- **Слева вверху:** счётчик FPS в CSP. Он показывает **настоящие** кадры, которые рисует игра.
- **Справа вверху:** оверлей NVIDIA. Он показывает кадры **на экране после генерации**.

Тестовый ПК: Intel Core i9-9900 (8 ядер, 16 потоков), GeForce RTX 3080 10 ГБ (драйвер 616.64), 16 ГБ DDR4-3600, Windows 10 22H2, CSP 0.3.0-preview622, dlssg_for_sm86 0.3.5.

![DLSS-G 2X, вид из кокпита: 62 настоящих fps, 124 fps на экране](docs/screenshots/fg2x-1.jpg)
![DLSS-G 2X, вид сзади: 55 настоящих fps, 112 fps на экране](docs/screenshots/fg2x-2.jpg)
![DLSS-G 2X, ночь: 53 настоящих fps, 105 fps на экране](docs/screenshots/fg2x-3.jpg)
![DLSS-G 2X, вид сбоку на закате: 58 настоящих fps, 116 fps на экране](docs/screenshots/fg2x-4.jpg)
![DLSS-G 2X, кокпит в дождь: 46 настоящих fps, 90 fps на экране](docs/screenshots/fg2x-5.jpg)
![DLSS-G 2X, вид спереди: 55 настоящих fps, 108 fps на экране](docs/screenshots/fg2x-6.jpg)
![DLSS-G 2X, ночь со статистикой рендера CSP: 59 настоящих fps, 119 fps на экране](docs/screenshots/fg2x-7.jpg)

### DLSS-G 4X

Тот же ПК с кнопкой **4X** в окне: примерно 40 настоящих кадров превращаются примерно в 160 на экране, без гостинга и статтеров.

![DLSS-G 4X, вид сзади под дождём: 41 настоящий кадр, 160 на экране](docs/screenshots/fg4x-1.jpg)
![DLSS-G 4X, тоннель: 40 настоящих, 159 на экране](docs/screenshots/fg4x-2.jpg)
![DLSS-G 4X, дождь на закате: 40 настоящих, 169 на экране](docs/screenshots/fg4x-3.jpg)
![DLSS-G 4X, из кокпита под дождём: 40 настоящих, 159 на экране](docs/screenshots/fg4x-4.jpg)

### Тест на ноутбуке

Ноутбук друга Acer Nitro 5 AN515-57: GeForce RTX 3050 Ti Laptop GPU (4 ГБ, драйвер 610.88), Core i5-11400H, 32 ГБ ОЗУ, Windows 11 25H2, Optimus (экран подключён к встроенной графике Intel), без ReShade (режим без ReShade), CSP preview634. 31 настоящий fps превращается в 60 на экране.

![DLSS-G 2X на ноутбуке с RTX 3050 Ti: 31 настоящий fps, 60 fps на экране](docs/screenshots/fg2x-laptop-1.jpg)
![DLSS-G 2X на ноутбуке с RTX 3050 Ti в тоннеле: 30 настоящих fps, 57 fps на экране](docs/screenshots/fg2x-laptop-2.jpg)

Тот же ноутбук на **4X**: 23 настоящих кадра превращаются в 89 на экране, и видеопамяти 4 ГБ на это хватило.

![DLSS-G 4X на ноутбуке с RTX 3050 Ti: 23 настоящих, 89 на экране](docs/screenshots/fg4x-laptop-1.jpg)

На карте с 4 ГБ видеопамяти мало. Мост подстраивается под это сам (`fg_vram_headroom_mib=auto`, см. [Как пользоваться](#как-пользоваться)): на такой карте он не держит лишнего запаса памяти и включает генерацию, даже если памяти немного не хватает, а окно тогда пишет "video memory is tight". Если игра подтормаживает, снизьте в CSP качество текстур или теней.

## Что нужно

- **Assetto Corsa** из Steam с **preview-версией Custom Shaders Patch** (0.3.0-preview или новее). Проверено на preview622 и preview634. Preview-версии CSP можно получить у автора CSP на [Patreon](https://www.patreon.com/c/x4fab/home).
- **DLSS-апскейл в CSP включён**, в любом режиме, включая DLAA. Генерация берёт из него глубину и векторы движения.
- **MSAA выключено**, в любом режиме DLSS: Content Manager, Настройки, Assetto Corsa, Графика: Сглаживание (MSAA) «Выкл.». С включённым MSAA генерация не включается, а окно AC DLSS-G пишет значение и файл `video.ini`, из которого оно прочитано. С DLAA снимите там ещё галочку «Быстрое сглаживание (FXAA)» (постобработку оставьте включённой), иначе за движущимися объектами будет шлейф.
- **Видеокарта NVIDIA RTX:**
  - RTX 50 поддерживает DLSS-G 2X, 3X и 4X сама.
  - RTX 40 поддерживает DLSS-G сама, но NVIDIA разрешает на ней только 2X: 3X и 4X оставлены для RTX 50. На ПК, где все видеокарты NVIDIA из серии RTX 40, установщик скачивает сторонний [MFG-Unlocker](https://github.com/dashdogy/MFG-Unlocker), который снимает это ограничение (неофициально). См. [RTX 40 и MFG-Unlocker](#rtx-40-и-mfg-unlocker).
  - RTX 30, в том числе ноутбучные вроде 3050 Ti, требует сторонний [dlssg_for_sm86](https://github.com/sdli1995/dlssg_for_sm86). RTX 2050 тоже: несмотря на название, это чип Ampere (GA107, SM86), как у серии RTX 30, и тестер запускал на ноутбуке с RTX 2050 режимы 2X, 3X и 4X на этой версии. Ставить dlssg_for_sm86 руками не нужно: на этих картах установщик сам скачивает закреплённую версию 0.3.5 из репозитория автора, проверяет её хеши и кладёт рядом с `acs.exe`. См. [Про dlssg_for_sm86](#про-dlssg_for_sm86). Нужен драйвер NVIDIA R580 или новее.
  - RTX 20 (2060, 2070 и 2080 с моделями Super и Ti, ноутбучные, TITAN RTX и Quadro RTX) тоже требует dlssg_for_sm86, который работает на RTX 20 начиная с версии 0.3.1: установщик ставит его туда так же, как на RTX 30. Тестер подтвердил 2X, 3X и 4X на RTX 2070 SUPER. См. [RTX 20](#rtx-20).
  - GTX 16 (GTX 1630, 1650 и 1660 с моделями Super и Ti), MX и T-серия не поддерживаются: у этих чипов Turing нет тензорных ядер и нет DLSS.
  - Видеокарты AMD Radeon не умеют DLSS: для них есть форк [ac-fsrfg](#nvidia-или-amd).
- **Windows 10 2004+ или Windows 11.** Аппаратное планирование GPU должно быть включено: Параметры > Система > Дисплей > Графика > Изменить стандартные параметры графики.
- **Ноутбук:** там же, в настройках графики, поставьте `acs.exe` в «Высокая производительность», чтобы игра шла на NVIDIA.
- **Интернет при первой установке.** Установщик скачивает NVIDIA Streamline 2.14.1 (около 276 МБ) с GitHub NVIDIA и проверяет хеш и подписи NVIDIA, на RTX 30, RTX 2050 или RTX 20 ещё dlssg_for_sm86 (около 30 МБ), а на ПК только с RTX 40 ещё MFG-Unlocker (около 3 МБ). При обновлении он их заново не скачивает, пока установленные файлы целы. Ни файлов NVIDIA, ни dlssg_for_sm86, ни MFG-Unlocker в проекте нет.
- **ReShade не обязателен.** Если стоит ReShade 6.8+ (версия с аддонами) как `dxgi.dll`, мост грузится через него. Если нет, мост сам ставится как `dxgi.dll`. Установщик выбирает режим сам.

## Установка

Сначала посмотреть эти шаги можно в [ролике 4Tash](https://www.youtube.com/watch?v=dXHG9-oGhWk).

1. Закройте Assetto Corsa и игровую сессию Content Manager.
2. Скачайте `ac-dlssg-<версия>.zip` из [Releases](https://github.com/flopsy2iqq/ac-dlssg/releases) и распакуйте в любую папку. В ней лежит `install.bat` и папки `docs`, `files`, `scripts` и `tools`.
3. Дважды щёлкните `install.bat`. Сначала откроется окно, в котором выбрана папка игры, найденная через Steam: проверьте её и нажмите **Выбор папки** (или выберите папку, в которой лежит `acs.exe`). Затем установщик скачает Streamline (на RTX 30, RTX 2050 или RTX 20 и dlssg_for_sm86, на RTX 40 и MFG-Unlocker), напишет, где лежат файлы лицензий NVIDIA (установка означает согласие с ними), и всё поставит. Если игра стоит в `C:\Program Files (x86)`, Windows спросит разрешение от имени администратора: подтвердите, и установка продолжится в новом окне. На RTX 40 и RTX 50 установщик ещё выключает для Assetto Corsa NVIDIA Smooth Motion, и Windows просит права администратора для этой одной настройки (см. [NVIDIA Smooth Motion](#nvidia-smooth-motion-rtx-40-и-rtx-50)). В конце окно ждёт Enter. После этого распакованную папку и архив можно удалить: программа удаления и сбор логов лежат в папке игры, в `ac-dlssg`.
4. Перед запуском игры включите DLSS в CSP: в Content Manager Настройки, Custom Shaders Patch, ADJUSTMENTS (группа Graphics), блок Upscaling: галочка Active, Method: NVIDIA DLSS (EXTRA FX тоже должен быть включён). В Настройки, Assetto Corsa, Графика поставьте Сглаживание (MSAA) на «Выкл.», в любом режиме DLSS. С DLAA (Quality: DLAA (100%)) снимите там ещё галочку «Быстрое сглаживание (FXAA)», а постобработку оставьте включённой, иначе за движущимися объектами будет шлейф. Затем запустите игру как обычно.
5. Выезжайте. Генерация включается сама, как только заработает DLSS в CSP. В паузе и в меню она выключена.

**Для опытных:** `install.bat -GameDir "D:\Games\assettocorsa"` ставит в эту папку без окна, а `install.bat -NoFolderDialog` берёт папку, найденную через Steam, ничего не спрашивая. Если загрузка не удалась (например, «remote server error»), установщик скажет, какой адрес открыть в браузере и какой файл положить рядом с `install.bat`; следующий запуск возьмёт этот файл и проверит его так же, как загрузку (см. [Если что-то не так](#если-что-то-не-так)).

**Обновление:** запустите `install.bat` новой сборки поверх старой. Он сам заменит файлы старой сборки, в том числе программу удаления в `ac-dlssg`, уберёт те, что новой больше не нужны, и сам переключится между режимом с ReShade и без него, если ReShade с тех пор поставили или убрали. Остановится он только на файлах, которые явно не от этого проекта, например на `dxgi.dll` другого мода. Streamline он заново не скачивает, если установленные файлы целы (у каждого закреплённый SHA-256 и подпись NVIDIA; тогда он пишет "Streamline 2.14.1 is already installed and verified; not downloaded again"), и dlssg_for_sm86 на RTX 30 или RTX 20 и MFG-Unlocker на RTX 40 тоже.

**Что меняется в папке игры:** `dxgi.dll` (это мост; с ReShade вместо него `ac-dlssg.dll` и две строки в `ReShade.ini`), папка `ac-dlssg` (Streamline в `sl`, `ac-dlssg.ini`, `logs`, запись об установке в `install`, а также `uninstall.bat`, `collect-logs.bat`, помощник для профиля драйвера `ac-dlssg-drs.exe` и папка `scripts` для них), Lua-приложение CSP в `apps\lua\AcDlssg`, а на RTX 30 или RTX 20 ещё `version.dll` и `dlssg_sm86.ini` рядом с `acs.exe` и папка `dlssg_sm86` с логами dlssg_for_sm86, а на RTX 40 MFG-Unlocker в `ac-dlssg\mfg\version.dll` и, после первого запуска, его настройки `RTXMFG-Universal.json`, `RTXMFG-Universal.status.json`, `RTX40MFG-UI.ini` и `RTX40MFG-UI-layout.ini` рядом с `acs.exe` (свой лог он пишет в `%TEMP%`). `collect-logs.bat` кладёт свои zip в `ac-dlssg`. Вне папки игры, на RTX 40 и RTX 50, меняется одна настройка профиля драйвера NVIDIA "Assetto Corsa" (Smooth Motion, см. ниже). Больше ничего.

**Для опытных:** `install.bat -NoSpoof` ставит без dlssg_for_sm86; на RTX 30 или RTX 20 генерации кадров тогда не будет. `install.bat -NoMfgUnlocker` ставит без MFG-Unlocker и убирает копию, которую положила прошлая установка; на RTX 40 генерация тогда работает в 2X. `install.bat -KeepSmoothMotion` не трогает профиль драйвера NVIDIA (см. следующий раздел).

### NVIDIA Smooth Motion (RTX 40 и RTX 50)

NVIDIA Smooth Motion это собственная генерация кадров драйвера NVIDIA. Она захватывает окно Assetto Corsa, даже когда приложение NVIDIA показывает её выключенной ([issue 10](https://github.com/flopsy2iqq/ac-dlssg/issues/10)), а поверх неё DLSS-G работать не может. Поэтому на ПК с RTX 40 или RTX 50 установщик выключает её, и только для Assetto Corsa:

- Он читает **Smooth Motion - Enabled APIs** (настройка `0xB0CC0875`, битовая маска: 1 DX12, 2 DX11, 4 Vulkan; если настройки нет, разрешены все) в профиле драйвера NVIDIA **Assetto Corsa** и в глобальном профиле. Если среди действующих API есть DX11, он пишет уведомление и снимает бит DX11 в профиле **Assetto Corsa**, обычно с «не задано» (7) на 5. Глобальный профиль и другие игры не меняются. Если DX11 уже исключён, он ничего не меняет.
- Какой профиль достаётся `acs.exe`, зависит от его папки: профиль NVIDIA **Assetto Corsa** подходит только к `acs.exe` в папке с именем `assettocorsa`, как в любой установке из Steam. В папке с другим именем драйвер может дать `acs.exe` готовый профиль другой игры, у которой тоже есть `acs.exe` (например, **ACS**). Такой профиль установщик не трогает, ведь изменение подействовало бы и на ту игру, и называет его в предупреждении. Чтобы всё же выключить там Smooth Motion, поставьте в этом профиле **Smooth Motion - Enabled APIs** в **5** через NVIDIA Profile Inspector (см. последний пункт); это подействует и на другую игру. Профиль, который вы сами сделали для `acs.exe`, меняется как обычно.
- Настройки драйвера NVIDIA защищены, поэтому Windows просит права администратора для этой одной настройки. Меняет её помощник установщика `<game>\ac-dlssg\ac-dlssg-drs.exe` (маленькая программа этого проекта, без выхода в сеть). Если отказаться, всё остальное всё равно установится; пока Smooth Motion включён, генерация кадров не запустится, и окно AC DLSS-G скажет почему.
- Установка запоминает прежнее значение, а `uninstall.bat` возвращает его, но только пока в профиле стоит значение, которое записал установщик: если вы с тех пор сами его меняли, оно остаётся как есть, и удаление так и пишет.
- `install.bat -KeepSmoothMotion` пропускает этот шаг и не трогает профиль драйвера. Изменение, которое сделала прошлая установка, остаётся записанным, и `uninstall.bat` всё равно его вернёт.
- `<game>\ac-dlssg\ac-dlssg-drs.exe smooth-motion status` показывает настройку в обоих профилях (только читает, без прав администратора).
- Вручную то же самое делается в [NVIDIA Profile Inspector](https://github.com/Orbmu2k/nvidiaProfileInspector) (он тоже просит права администратора): выберите профиль **Assetto Corsa**, поставьте **Smooth Motion - Enabled APIs** в **5**, нажмите **Apply changes** и перезапустите игру. Чтобы вернуть, щёлкните настройку правой кнопкой и выберите "Delete user-defined value" (или поставьте прежнее значение).

Сам мост настройки драйвера никогда не меняет; это делает только установщик, этим шагом.

## Как пользоваться

- **Ctrl+F10** включает и выключает генерацию, так удобно сравнить одну и ту же сцену.
- Счётчик FPS в CSP показывает настоящие кадры. Чтобы видеть кадры на экране, нужен внешний счётчик: оверлей NVIDIA (Alt+R), RTSS и т. п.
- Пока CSP делает накопительный скриншот (моушн-шот), генерация кадров сама выключается, чтобы снимок получился как надо; потом она включается снова.
- Настройки лежат в `<игра>\ac-dlssg\ac-dlssg.ini`: `start_with_fg`, `hotkey`, `log_level`, `fg_multiplier` (2, 3 или 4; его тоже записывает **Save as default**), `fg_vram_headroom_mib` и `mfg_unlocker` (1, по умолчанию, загружает MFG-Unlocker, который установщик положил в `ac-dlssg\mfg` на RTX 40; 0 оставляет 2X от NVIDIA).
  - `fg_vram_headroom_mib=auto` (по умолчанию) это запас видеопамяти сверх того, что нужно генерации, подобранный под видеокарту: без запаса, если бюджет видеопамяти карты меньше 6 ГБ, и 256 МиБ, если больше. С `auto` генерация включается и тогда, когда для 2X не хватает не больше 128 МиБ (или десятой части нужного, если это больше) и свободна хотя бы половина нужного. Число МиБ вместо `auto` держит свободным ровно столько и без нехватки генерацию не включает. Если генерацию выключает именно это число, а с `auto` она бы работала, мод исправляет это сам: сразу переходит на `auto`, сохраняет `fg_vram_headroom_mib=auto` в `ac-dlssg.ini`, а окно пишет "Video memory setting fixed". Перезапуск не нужен.
  - При обновлении старый вариант по умолчанию `fg_vram_headroom_mib=512` или `=0` (со строкой комментария, которую над ним записал установщик) заменяется на `auto`; значение, которое вы поставили сами, остаётся.
- Окно **AC DLSS-G** (панель приложений CSP, в обоих режимах установки: в игре подведите мышь к правому краю экрана, выедет панель приложений, и нажмите на логотип AC DLSS-G; в первый раз окно открывается само) даёт тот же переключатель, показывает, почему генерация выключена, настоящие и итоговые FPS, время моста на GPU и видеопамять, а кнопка **Save as default** сохраняет текущие переключатели в `ac-dlssg.ini`.
  - **2X / 3X / 4X** выбирают, сколько кадров показывается на один настоящий; выбор действует сразу. 3X и 4X нужны видеокарта и драйвер, которые их позволяют: RTX 50, RTX 40 через MFG-Unlocker (неофициально), или RTX 30 и RTX 20 через dlssg_for_sm86, если генерация кадров NVIDIA на них сообщает о поддержке нескольких кадров. Кнопка выше того, что позволяет карта, неактивна, а подсказка при наведении объясняет почему: "NVIDIA enables 3X/4X only on RTX 50" на RTX 40 без MFG-Unlocker, "MFG-Unlocker is loaded but did not unlock 3X/4X", если он не сработал, "not supported by this GPU/driver" в остальных случаях. Под кнопками написано, когда используется меньший множитель и почему (предел карты или нехватка видеопамяти для большего).
  - Строка видеокарты в разделе Details пишет ", RTX 40 via MFG-Unlocker (unofficial)", когда MFG-Unlocker открыл 3X/4X, и ", MFG-Unlocker loaded but did not unlock", когда Streamline по-прежнему разрешает только 2X.
  - Под строкой видеопамяти оранжевым пишется "video memory is tight ... frame generation on anyway", если мост включил генерацию почти без запаса памяти. Если он держит её выключенной, строка состояния пишет "Off: not enough video memory ... lower CSP texture quality, shadows or the render resolution".
  - После **Save as default** окно пишет **Restart the game to apply**: сохранённые переключатели будут при следующем запуске игры (в текущей сессии они уже действуют).

## Удаление

Откройте папку игры (в Steam: правой кнопкой по Assetto Corsa, Управление, Просмотреть локальные файлы), в ней папку `ac-dlssg`, и дважды щёлкните `uninstall.bat`. Он вернёт всё, что поменял установщик, и уберёт мост, Streamline, Lua-приложение, а также файлы dlssg_for_sm86 и MFG-Unlocker, которые положил установщик; dlssg_for_sm86 или MFG-Unlocker, стоявшие у вас раньше, остаются. После Enter в конце он удаляет и себя, `collect-logs.bat` и `scripts`. Логи и настройки остаются в `<игра>\ac-dlssg`; после удаления эту папку можно просто удалить. Чтобы удалить и их за один запуск, запустите там вместо этого `uninstall.bat -RemoveData`: так удаляется вся папка `<игра>\ac-dlssg`, а также логи и кэш dlssg_for_sm86 и настройки MFG-Unlocker рядом с `acs.exe` и его логи в `%TEMP%`, если их ставил установщик (у MFG-Unlocker — даже если потом установщик его убрал). То же делает `tools\uninstall.bat` из распакованной папки, если она у вас ещё есть; у версии 1.0.0 есть только он.

## Если что-то не так

- **При установке «download of ... failed» (или «remote server error»).** Не удалась загрузка с GitHub. В сообщении есть адрес: откройте его в браузере, он сохранит файл, который назван в сообщении (например, `streamline-sdk-v2.14.1.zip`), положите этот файл рядом с `install.bat` и запустите `install.bat` ещё раз. Установщик возьмёт его вместо загрузки и проверит так же (размер, SHA-256 и подписи NVIDIA); файл, который не совпадает, он не примет.
- **Игра запускается, но FPS не меняется.** Посмотрите `<игра>\ac-dlssg\logs\bridge.log`. Строка `fg: DLSS-G on` значит, что генерация работает. Строки `fg: frame without DLSS-G: <причина>` или `DLSS-G is not supported on this adapter (...)` объясняют, почему нет.
- **"Not enough video memory" в окне.** Генерации нужно столько памяти, сколько написано в окне. Снизьте в CSP качество текстур, теней или разрешение рендера; мост проверяет снова каждые 60 кадров и включает генерацию, когда памяти хватает.
- **Рывки или плохой 1% low при генерации на мониторе с G-Sync или FreeSync.** Так бывает, когда кадров на экране больше, чем герц у монитора, а VSync выключен (например, 2X при 83 настоящих кадрах, то есть 166, на мониторе 144 Гц). Включите: Панель управления NVIDIA > Управление параметрами 3D > Программные настройки > Assetto Corsa (`acs.exe`): **Вертикальный синхроимпульс = Вкл.**, G-Sync оставьте включённым. Reflex тогда сам держит кадры чуть ниже частоты монитора, так NVIDIA и советует настраивать генерацию кадров ([issue 3](https://github.com/flopsy2iqq/ac-dlssg/issues/3)).
- **RTX 40: окно пишет "MFG-Unlocker loaded but did not unlock".** Streamline по-прежнему разрешает только 2X. В `bridge.log` есть строка `fg: DLSS-G provider: <путь>, version <версия>`: MFG-Unlocker правит только те версии провайдера, которые знает, а настройка в приложении NVIDIA может подставить другую. Собственный лог MFG-Unlocker лежит в `%TEMP%\RTXMFG-acs-<id>.log`; `collect-logs.bat` его тоже собирает.
- **Шлейф ночью или за фарами:** поставьте в CSP пресет DLSS **M** (Content Manager: Настройки, Custom Shaders Patch, ADJUSTMENTS, Upscaling, DLSS preset). На тестовом ПК стоит M.
- **В окне "NVIDIA Smooth Motion ... is active for Assetto Corsa"** (RTX 40 и RTX 50, [issue 10](https://github.com/flopsy2iqq/ac-dlssg/issues/10)). Smooth Motion это собственная генерация кадров драйвера NVIDIA. Она может захватить Assetto Corsa, даже когда приложение NVIDIA показывает её выключенной, а поверх неё DLSS-G работать не может, поэтому мост пропускает игру. Запустите `install.bat` ещё раз и подтвердите запрос Windows: он выключит Smooth Motion для Assetto Corsa ([см. выше](#nvidia-smooth-motion-rtx-40-и-rtx-50)); затем перезапустите игру. Вручную это делается в [NVIDIA Profile Inspector](https://github.com/Orbmu2k/nvidiaProfileInspector) (он просит права администратора): выберите профиль **Assetto Corsa**, поставьте **Smooth Motion - Enabled APIs** (настройка `0xB0CC0875`) в **5**: это снимает бит DX11 (2) и оставляет DX12 и Vulkan. Нажмите **Apply changes** и перезапустите игру. Если окно пишет то же самое, проверьте ещё глобальный профиль (**_GLOBAL_DRIVER_PROFILE**) и поставьте там то же значение.
- **В окне "NVIDIA Smooth Motion ... is on for AC", хотя `install.bat` её выключил.** Тогда окно называет профиль и следующий шаг. "... though the profile "Assetto Corsa" keeps DX11 out" значит, что профиль игры уже исключает DX11 и `install.bat` там больше нечего делать: в NVIDIA Profile Inspector поставьте **Smooth Motion - Enabled APIs** в **5** ещё и в глобальном профиле (**_GLOBAL_DRIVER_PROFILE**, он же "Base Profile"), нажмите **Apply changes** и перезапустите игру. "acs.exe gets another game's NVIDIA profile" значит, что игра лежит не в папке с именем `assettocorsa`, а такой профиль установщик не трогает ([см. выше](#nvidia-smooth-motion-rtx-40-и-rtx-50)): поставьте то же значение в профиле, который называет окно.
- **VR** не поддерживается и не планируется. Генерация кадров работает в цепочке, которая показывает игру на мониторе, а шлем получает кадры от SteamVR, рантайма Oculus или OpenXR, и они сами их выдают и перепроецируют; NVIDIA не поддерживает DLSS Frame Generation в VR. Если Assetto Corsa запущена в режиме OpenVR, Oculus или OpenXR, ac-dlssg сам выключается. Для плавности в VR используйте синтез кадров самого рантайма: SteamVR Motion Smoothing, Meta ASW (в CSP: Display mode: VR, Use ASW 2.0) или перепроекцию вашего рантайма OpenXR.
- **Нейронный рендеринг:** встроенный в CSP Neural Rendering работает вместе с ac-dlssg. Сторонние аддоны ReShade **DLSS 5 Bridge** (`dlss5-bridge.addon64`) и **RenoDX DLSS5** (`renodx-dlss5.addon64`) пока не могут работать вместе с ac-dlssg: DLSS 5 Bridge подменяет вызов DLSS у CSP, генерация не получает глубину и векторы движения, а перехватывают они одни и те же функции NVIDIA. Пока один из них загружен, мост пропускает игру, и окно так и пишет. Используйте вместо них встроенный в CSP Neural Rendering или уберите аддон (или снимите его галочку на вкладке Add-ons в ReShade), чтобы работала генерация кадров.
- **Предупреждения Streamline** (строки `sl:` в `bridge.log` и `sl.log`): `slDLSSGGetState must be synchronized with the present thread` и `Invalid backbuffer resource extent` один раз при запуске, а `Couldn't lock the mutex on async present` или `Out of order frame` сразу после выключения генерации безвредны. Они бывают на любом драйвере, в рабочих логах тоже.
- **"Bridge and window versions differ" в окне.** Мост и приложение AC DLSS-G из разных релизов. Закройте игру и запустите `install.bat` одного релиза ещё раз.
- **Игра вылетает или не запускается.** Сначала дважды щёлкните `<игра>\ac-dlssg\collect-logs.bat` и сохраните zip (см. следующий пункт), затем запустите `<игра>\ac-dlssg\uninstall.bat`, игра вернётся в прежнее состояние. Zip останется в `<игра>\ac-dlssg`.
- **Сообщить о проблеме:** после закрытия игры дважды щёлкните `<игра>\ac-dlssg\collect-logs.bat`. Он только читает файлы и кладёт один zip в `<игра>\ac-dlssg`; полный путь к нему окно пишет в конце. Приложите этот zip к [issue на GitHub](https://github.com/flopsy2iqq/ac-dlssg/issues).

## Ограничения

- 3X и 4X работают только там, где их позволяют видеокарта и драйвер (RTX 50, RTX 40 через MFG-Unlocker, или RTX 30 и RTX 20 через dlssg_for_sm86); в остальных случаях мост использует 2X и пишет об этом в окне.
- MFG-Unlocker на RTX 40 автор ac-dlssg не проверял, у него нет карты RTX 40; напишите, как он у вас работает.
- Окна приложений CSP и интерфейс на экране при быстром движении могут давать мелкие артефакты. Буфер без интерфейса запланирован.
- Не поддерживаются: VR (мост сам выключается), тройные мониторы (экспериментально, включаются переключателем, см. [Тройные мониторы (экспериментально)](#тройные-мониторы-экспериментально)), HDR, MSAA, `EXCLUSIVE_FULLSCREEN=1`, `OLD_SWAPCHAIN=1`, вывод с чёрными полосами.
- Другие апскейлеры CSP (FSR, XeSS) не дают данных, которые нужны генерации кадров.

<a id="тройные-мониторы-нужна-помощь"></a>

## Тройные мониторы (экспериментально)

В режиме тройных мониторов Assetto Corsa CSP рисует все три экрана в одном кадре, одним вызовом DLSS. Генерация кадров может работать с этим кадром как с одним экраном, это включается переключателем. Подходят ровно стоящие экраны, а начиная с 1.3.1 и боковые экраны, повёрнутые к вам на одинаковый угол. Добавьте в конец `<game>\ac-dlssg\ac-dlssg.ini` две строки:

```ini
[experimental]
triple_fg=1
```

- DLSS в CSP требует Extra FX, а он в тройном режиме по умолчанию выключен: в Content Manager откройте Настройки, Custom Shaders Patch, EXTRA FX, включите его и включите "Allow in triple or other multi-view modes".
- В виде из кокпита приложение CSP берёт камеру из раскладки тройных экранов CSP; в виде от третьего лица всё окно один вид и работает как один экран.
- **Повёрнутые боковые экраны:** камера среднего экрана берётся для всего кадра, поэтому на боковых возможны артефакты. Тестер с тремя экранами 1440p под 35 градусов и RTX 5080 их не увидел ни в 2X, ни в 3X, ни в 4X ([issue 14](https://github.com/flopsy2iqq/ac-dlssg/issues/14)).
- **Несимметричная раскладка** (боковые экраны разного размера или под разными углами): генерация кадров выключена, и окно пишет "triple screens: frame generation needs symmetric side screens (the same size, turned by the same angle)". Небольшие расхождения из-за измерений вручную не мешают.
- Окно пишет "Experimental: triple-screen frame generation." Пожалуйста, напишите, как оно работает, в [issue на GitHub](https://github.com/flopsy2iqq/ac-dlssg/issues), с разрешением мониторов и zip от `<game>\ac-dlssg\collect-logs.bat`.

Без переключателя тройной режим, как и раньше, выключен, а окно называет переключатель.

### Тройные мониторы: диагностика

Для конфигураций, где генерация кадров пока не работает, мост умеет записать, как CSP раскладывает DLSS по трём экранам; эти логи решат, сможет ли она там работать и как. `triple_diag=1` держит генерацию кадров выключенной, в том числе вместе с `triple_fg=1`.

1. Добавьте в конец `<game>\ac-dlssg\ac-dlssg.ini` две строки:
   ```ini
   [debug]
   triple_diag=1
   ```
2. Проверьте, что DLSS в CSP работает в тройном режиме: DLSS в CSP требует Extra FX, а он в тройном режиме по умолчанию выключен (Content Manager: Настройки, Custom Shaders Patch, EXTRA FX: включите его и включите "Allow in triple or other multi-view modes"). Запустите сессию в режиме тройных мониторов и проедьте минуту. Генерация кадров при этом выключена: мост, как обычно, подменяет цепочку обмена игры и пишет вызовы DLSS из CSP в `bridge.log`, а приложение CSP пишет раскладку тройных экранов в собственный лог CSP. Если вызовов DLSS нет, `bridge.log` сообщит об этом через 600 кадров ("no counted DLSS evaluate").
3. Закройте игру, дважды щёлкните `<game>\ac-dlssg\collect-logs.bat` и приложите zip к [issue на GitHub](https://github.com/flopsy2iqq/ac-dlssg/issues), указав разрешение мониторов.
4. Верните `triple_diag=0` (или удалите эти две строки).

Тройной режим AC работает и в окне на одном мониторе, так что и то, и другое можно попробовать без трёх мониторов; больше всего помогут логи с настоящих тройных конфигураций.

<a id="ищем-тестера-с-rtx-20"></a>

<a id="rtx-20-экспериментально"></a>

## RTX 20

Начиная с версии 0.3.1 dlssg_for_sm86 запускает генерацию кадров DLSS и на RTX 20 (Turing): 2060, 2070 и 2080, в том числе Super, Ti и ноутбучных, а также на TITAN RTX и Quadro RTX. В его README сказано, что RTX 20 использует тот же стандартный `dlssg_sm86.ini`, что и RTX 30, а автор проверял 0.3.x на RTX 2080 Ti. Поэтому установщик ставит dlssg_for_sm86 на RTX 20 так же, как на RTX 30, а окно AC DLSS-G пишет "RTX 20 via dlssg_for_sm86 (experimental)".

Тестер подтвердил работу на RTX 2070 SUPER: 52 настоящих fps стали 104 на 2X, 43 стали 130 на 3X и 39 стали 156 на 4X, без фризов и вылетов. Спасибо всем, кто откликнулся, и владельцу ноутбука с RTX 2050, который запускал на этом чипе Ampere 2X, 3X и 4X сначала на своей тестовой сборке, а потом на тестовой сборке 1.2.0. Тестеров теперь хватает, поэтому новые issue «RTX 20 tester» создавать не нужно.

- **Какие карты:** чип Turing с тензорными ядрами, в названии которого есть RTX. Установщик различает их по PCI ID устройства и по названию, которое сообщает Windows. У GTX 16 (в том числе собранных на чипе RTX 2060, как некоторые GTX 1660 SUPER и GTX 1650), MX и T-серии нет тензорных ядер и нет DLSS; установщик так и пишет и dlssg_for_sm86 туда не ставит. Запускайте установщик с установленным драйвером NVIDIA: без него Windows называет карту "Microsoft Basic Display Adapter", и установщик dlssg_for_sm86 не ставит, а пишет, что нужно установить драйвер и снова запустить `install.bat`.
- **Что нужно:** Windows 10 (2004 или новее) или 11 с включённым аппаратным планированием GPU, Assetto Corsa с preview-версией CSP 0.3.0 и включённым DLSS, драйвер NVIDIA R580 или новее.
- **Множители:** 3X и 4X появляются, только если генерация кадров NVIDIA на этой карте сообщает о поддержке нескольких кадров; мост никогда не идёт выше того, что позволяет Streamline, и выше 4X.
- **Если не работает:** создайте issue и приложите zip из `ac-dlssg\collect-logs.bat`. `ac-dlssg\uninstall.bat` возвращает папку игры как было.

## Про dlssg_for_sm86

NVIDIA разрешает DLSS-G только на RTX 40 и новее. Сторонний [dlssg_for_sm86](https://github.com/sdli1995/dlssg_for_sm86) от sdli1995 (с работой Coldwood1026 для RTX 20) снимает это ограничение на RTX 30 (и на RTX 2050, это тоже чип Ampere), а начиная с версии 0.3.1 и на RTX 20 (подтверждено на RTX 2070 SUPER, см. [RTX 20](#rtx-20)). Автор согласен, что этот проект ссылается на него.

- ac-dlssg его не содержит и не меняет. На RTX 30, RTX 2050 или RTX 20 установщик скачивает на ваш ПК ровно `version.dll` и `dlssg_sm86.ini` версии 0.3.5 (коммит `9621db5`) из репозитория автора, до установки проверяет их git-хеши (и SHA-256 `version.dll`) и сначала выводит это предупреждение. `version.dll`, который лежал в папке игры до установки, он никогда не заменяет.
- У того репозитория нет файла LICENSE. В README сказано, что исходники под GPLv3, но они не опубликованы.
- Он содержит `nvngx_dlssg.dll` от NVIDIA, лицензия на который не менялась.
- Его использование на RTX 30 или RTX 20 обходит техническое ограничение, что запрещает пункт 4.d лицензии NVIDIA RTX SDKs для её лицензиатов.

Ставить его или нет, решаете вы: `install.bat -NoSpoof` ставит без него, а `<игра>\ac-dlssg\uninstall.bat` его убирает.

## RTX 40 и MFG-Unlocker

NVIDIA разрешает на RTX 40 генерацию кадров только 2X, а 3X и 4X (генерацию нескольких кадров) включает лишь на RTX 50. [MFG-Unlocker](https://github.com/dashdogy/MFG-Unlocker) от dashdogy снимает это ограничение на RTX 40 ([issue 2](https://github.com/flopsy2iqq/ac-dlssg/issues/2)).

- ac-dlssg его не содержит и не меняет. На ПК, где все видеокарты NVIDIA из серии RTX 40 (рядом нет RTX 30 или RTX 50), установщик скачивает на ваш ПК файл релиза `MFGUnlocker-v1.5.0-hotfix.1.zip` версии 1.5.0-hotfix.1 с GitHub автора, до установки проверяет размер и SHA-256 архива и SHA-256 `MFGUnlocker.dll` в нём и сначала выводит это предупреждение.
- Он кладёт его в `<игра>\ac-dlssg\mfg\version.dll`, а не рядом с `acs.exe`. Мост загружает его оттуда по полному пути при запуске, до Streamline: только на RTX 40, только закреплённый файл, никогда вместе с dlssg_for_sm86 и не при `mfg_unlocker=0` или `enabled=0` в `ac-dlssg.ini`. В `bridge.log` написано, сколько заняла загрузка.
- Если скачать не удалось или хеш не совпал, установщик пишет об этом и ставит всё остальное; генерация тогда остаётся в 2X.
- MFG-Unlocker, который вы сами поставили рядом с `acs.exe`, остаётся как есть, и установщик тогда свою копию не добавляет.
- `version.dll` другого мода рядом с `acs.exe` тоже остаётся как есть. Если Windows загружает его вместе с игрой (Windows 10 загружает), мост считает его сборкой dlssg_for_sm86 и MFG-Unlocker рядом с ним не загружает; установщик об этом предупреждает, и это написано в `bridge.log`.
- Его код под лицензией MIT. В нём есть и данные, полученные из Intel XeSS, на них остаются условия Intel. Это не проект NVIDIA.
- Он правит код DLSS-G от NVIDIA (`sl.dlss_g.dll`, `nvngx_dlssg.dll`) в памяти; файлы на диске не меняются. Снятие ограничения NVIDIA «только RTX 50» обходит техническое ограничение, что запрещает пункт 4.d лицензии NVIDIA RTX SDKs для её лицензиатов.
- У него своё меню (Backspace). Оставьте там генерацию кадров на "Follow game", чтобы решали кнопки 2X/3X/4X в окне AC DLSS-G; они не выходят за 4X и учитывают проверку видеопамяти.
- С ним игра может дольше загружаться.
- В трекере MFG-Unlocker (issues 76 и 84) описана видеопамять, которая терялась при каждой новой настройке генерации кадров. Версия 1.5.0-hotfix.1 — это 1.5.0 плюс только это исправление (pull request 80 автора), и именно её закрепляет установщик. Копию 1.5.0 от прошлой установки он заменит при следующем запуске `install.bat`.

Ставить его или нет, решаете вы: `install.bat -NoMfgUnlocker` ставит без него (и убирает его), `mfg_unlocker=0` в `<игра>\ac-dlssg\ac-dlssg.ini` не даёт ему загружаться, а `<игра>\ac-dlssg\uninstall.bat` его удаляет.

## Как это работает (кратко)

- `ac-dlssg.dll` (или `dxgi.dll` в режиме без ReShade) экспортирует функции DXGI и подменяет цепочку обмена DirectX 11, которую создаёт CSP, своим посредником.
- Каждый кадр через общую текстуру копируется в цепочку обмена DirectX 12, созданную через NVIDIA Streamline 2.14.1, с маркерами Reflex и PCL.
- Вызов DLSS в CSP перехватывается. Его глубина и векторы движения копируются в общие текстуры и помечаются для DLSS-G.
- Lua-приложение CSP `AcDlssg` пишет камеру в общую память. Мост собирает из неё константы камеры для Streamline.

## Сборка из исходников

Нужны Visual Studio 2022 Build Tools (MSVC 14.44), Windows SDK 10.0.22621 и CMake.

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\fetch-deps.ps1
cmake -S . -B build -G "Visual Studio 17 2022" -A x64
cmake --build build --config Release
build\Release\acdb_tests.exe
powershell -NoProfile -ExecutionPolicy Bypass -File tools\make-test-package.ps1
```

`fetch-deps.ps1` кладёт закреплённые версии Streamline SDK и заголовков NVAPI в `deps\`, эта папка не попадает в git.

## Сайт

<https://flopsy2iqq.github.io/ac-dlssg/ru/> делает `site/build.py`, а публикует GitHub Pages из папки `docs/` ветки `main`. Не правьте страницы в `docs/` руками: меняйте файлы в `site/`, этот README или `docs/INSTALL*.md`, затем запустите `python site/build.py`. Ему нужен только Python, и он скажет, если ссылка ведёт в никуда. После выхода новой версии запустите `python site/build.py --release` и отправьте изменения, тогда кнопки загрузки поведут к ней.

## Благодарности

- [dlssg_for_sm86](https://github.com/sdli1995/dlssg_for_sm86) от sdli1995, с работой Coldwood1026: DLSS-G на RTX 30 и RTX 20. Установщик скачивает его из репозитория автора на вашем ПК.
- [MFG-Unlocker](https://github.com/dashdogy/MFG-Unlocker) от dashdogy (MIT, с данными из Intel XeSS на условиях Intel): 3X и 4X на RTX 40. Установщик скачивает его с релиза автора на вашем ПК.
- [NVIDIA Streamline](https://github.com/NVIDIA-RTX/Streamline): SDK, через который работают DLSS Frame Generation и Reflex. Его DLL скачиваются с релиза NVIDIA на вашем ПК.
- [dlss5-bridge](https://github.com/NIGos/dlss5-bridge) (MIT): способ перехватить вызов DLSS в CSP.
- [open-shaders](https://github.com/alandtse/open-shaders) и [Community Shaders](https://github.com/doodlum/skyrim-community-shaders): схема «игра на DirectX 11 плюс цепочка обмена DirectX 12 через Streamline».

## Проверка скачанного архива

Каждый архив релиза собирает GitHub Actions из этого репозитория, а у архива и `ac-dlssg.dll` есть аттестация сборки. В описании релиза указан SHA-256 обоих файлов. Проверить скачанный файл через GitHub CLI:

```
gh attestation verify ac-dlssg-1.3.1.zip --repo flopsy2iqq/ac-dlssg
```

## Поддержать автора

ac-dlssg бесплатный, и все функции останутся бесплатными. Если хотите сказать спасибо, можно [угостить автора кофе на Ko-fi](https://ko-fi.com/flopsy2iq) или [подписаться на Patreon](https://www.patreon.com/c/flopsy2iq). Это по желанию.

## Лицензия

GPL-3.0. См. [LICENSE](LICENSE).
