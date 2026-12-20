// Values and units match qBittorrent’s WebAPI. A page only shows fields the connected server supplies.
extension PreferencePage {
    package static let all: [Self] = [downloads, connection, speed, bitTorrent, rss, webUI, advanced]

    private static let downloads = Self("Загрузки", "arrow.down.circle", [
        .init("При добавлении торрента", [
            .init("torrent_content_layout", "Структура папок", .choice([
                    .init("Original", "Исходная"),
                    .init("Subfolder", "Создавать подпапку"),
                    .init("NoSubfolder", "Без подпапки")
                ])),
            .init("add_stopped_enabled", "Добавлять торренты остановленными"),
            .init("add_to_top_of_queue", "Добавить в начало очереди"),
            .init("torrent_stop_condition", "Условие остановки", .choice([
                    .init("None", "Нет"),
                    .init("MetadataReceived", "Получены метаданные"),
                    .init("FilesChecked", "Файлы проверены")
                ])),
            .init("merge_trackers", "Объединять трекеры дубликатов"),
            .init("auto_delete_mode", "Удалять исходный .torrent", .choice([
                    .init("0", "Никогда"),
                    .init("1", "После добавления"),
                    .init("2", "Даже при отмене")
                ])),
        ]),
        .init("Файлы на сервере",
              note: "Укажите пути на сервере qBittorrent. Изменение папки может переместить раздачи с автоматическим управлением.", [
            .init("save_path", "Папка по умолчанию", .text),
            .init("temp_path_enabled", "Отдельная папка для неполных загрузок"),
            .init("temp_path", "Папка неполных загрузок", .text, when: "temp_path_enabled"),
            .init("preallocate_all", "Заранее выделять место для всех файлов"),
            .init("incomplete_files_ext", "Добавлять .!qB к неполным файлам"),
            .init("use_unwanted_folder", "Переносить пропущенные файлы в .unwanted"),
        ]),
        .init("Управление раздачами", [
            .init("auto_tmm_enabled", "Режим по умолчанию", .choice([
                    .init("false", "Ручной"),
                    .init("true", "Автоматический")
                ])),
            .init("torrent_changed_tmm_enabled", "При смене категории раздачи", .choice([
                    .init("true", "Перемещать файлы"),
                    .init("false", "Включать ручной режим")
                ])),
            .init("save_path_changed_tmm_enabled", "При смене папки по умолчанию", .choice([
                    .init("true", "Перемещать файлы"),
                    .init("false", "Включать ручной режим")
                ])),
            .init("category_changed_tmm_enabled", "При смене папки категории", .choice([
                    .init("true", "Перемещать файлы"),
                    .init("false", "Включать ручной режим")
                ])),
            .init("use_category_paths_in_manual_mode", "Учитывать папки категорий в ручном режиме"),
        ]),
        .init("Копии торрент-файлов", [
            .init("torrent_files_backup_enabled", "Сохранять копии .torrent"),
            .init("torrent_files_backup_dir", "Папка для копий", .text, when: "torrent_files_backup_enabled"),
            .init("torrent_files_finished_backup_dir_enabled", "Сохранять копии .torrent после загрузки"),
            .init("torrent_files_finished_backup_dir", "Папка завершённых", .text, when: "torrent_files_finished_backup_dir_enabled"),
            .init("remove_torrent_file_backup", "Удалять копию при удалении раздачи"),
        ]),
        .init("Автоматическое добавление",
              note: "qBittorrent добавляет файлы .torrent из этих папок на сервере.", [
            .init("scan_dirs", "Отслеживаемые папки", .folders),
        ]),
        .init("Исключения", [
            .init("excluded_file_names_enabled", "Пропускать файлы по имени"),
            .init("excluded_file_names", "Маски файлов, по одной в строке", .lines, when: "excluded_file_names_enabled"),
        ]),
        .init("Уведомления по почте",
              note: "Письма отправляет сервер. Уведомления macOS можно изменить в настройках Bitwing.", [
            .init("mail_notification_enabled", "Отправлять письмо по завершении загрузки"),
            .init("mail_notification_sender", "Отправитель", .text, when: "mail_notification_enabled"),
            .init("mail_notification_email", "Получатель", .text, when: "mail_notification_enabled"),
            .init("mail_notification_smtp", "Сервер SMTP", .text, when: "mail_notification_enabled"),
            .init("mail_notification_encryption_type", "Защита SMTP", .choice([
                    .init("None", "Нет"),
                    .init("STARTTLS", "STARTTLS"),
                    .init("SMTPS", "SMTPS")
                ]), when: "mail_notification_enabled"),
            .init("mail_notification_auth_enabled", "Аутентификация SMTP", .toggle, when: "mail_notification_enabled"),
            .init("mail_notification_username", "Имя пользователя SMTP", .text, when: "mail_notification_auth_enabled"),
            .init("mail_notification_password", "Новый пароль SMTP", .password, when: "mail_notification_auth_enabled"),
        ]),
    ])

    private static let connection = Self("Соединение", "network", [
        .init("Входящие соединения",
              note: "Порт 0 означает случайный порт при запуске.", [
            .init("bittorrent_protocol", "Протокол соединения с пирами", .choice([
                    .init("0", "TCP и μTP"),
                    .init("1", "TCP"),
                    .init("2", "μTP")
                ])),
            .init("listen_port", "Порт входящих соединений", .number(0...65535)),
            .init("upnp", "Перенаправлять порт через UPnP / NAT-PMP"),
            .init("ssl_enabled", "Принимать SSL-соединения"),
            .init("ssl_listen_port", "Порт SSL", .number(0...65535), when: "ssl_enabled"),
        ]),
        .init("Лимиты соединений",
              note: "Значение −1 снимает ограничение.", [
            .init("max_connec", "Соединений всего", .number(-1...Int(Int32.max))),
            .init("max_connec_per_torrent", "Соединений на раздачу", .number(-1...Int(Int32.max))),
            .init("max_uploads", "Слотов отдачи всего", .number(-1...Int(Int32.max))),
            .init("max_uploads_per_torrent", "Слотов отдачи на раздачу", .number(-1...Int(Int32.max))),
        ]),
        .init("Прокси-сервер", [
            .init("proxy_type", "Тип прокси", .choice([
                    .init("None", "Нет"),
                    .init("SOCKS4", "SOCKS4"),
                    .init("SOCKS5", "SOCKS5"),
                    .init("HTTP", "HTTP")
                ])),
            .init("proxy_ip", "Адрес прокси", .text, when: "proxy_type"),
            .init("proxy_port", "Порт прокси", .number(1...65535), when: "proxy_type"),
            .init("proxy_hostname_lookup", "Разрешать имена через прокси", .toggle, when: "proxy_type"),
            .init("proxy_auth_enabled", "Аутентификация на прокси", .toggle, when: "proxy_type"),
            .init("proxy_username", "Логин прокси", .text, when: "proxy_auth_enabled"),
            .init("proxy_password", "Новый пароль прокси", .password, when: "proxy_auth_enabled"),
            .init("proxy_bittorrent", "Использовать прокси для BitTorrent", .toggle, when: "proxy_type"),
            .init("proxy_peer_connections", "Подключаться к пирам через прокси", .toggle, when: "proxy_bittorrent"),
            .init("proxy_rss", "Использовать прокси для RSS", .toggle, when: "proxy_type"),
            .init("proxy_misc", "Использовать прокси для других запросов", .toggle, when: "proxy_type"),
        ]),
        .init("Фильтр IP-адресов", [
            .init("ip_filter_enabled", "Фильтровать IP-адреса"),
            .init("ip_filter_path", "Файл фильтра на сервере", .text, when: "ip_filter_enabled"),
            .init("ip_filter_trackers", "Применять фильтр к трекерам", .toggle, when: "ip_filter_enabled"),
            .init("banned_IPs", "Заблокированные IP-адреса, по одному в строке", .lines),
        ]),
        .init("Сеть I2P", [
            .init("i2p_enabled", "Использовать I2P"),
            .init("i2p_address", "Адрес SAM", .text, when: "i2p_enabled"),
            .init("i2p_port", "Порт SAM", .number(0...65535), when: "i2p_enabled"),
            .init("i2p_mixed_mode", "Смешанный режим I2P", .toggle, when: "i2p_enabled"),
            .init("i2p_pex_enabled", "Обмен пирами I2P", .toggle, when: "i2p_enabled"),
            .init("i2p_inbound_quantity", "Входящих туннелей", .number(1...16), when: "i2p_enabled"),
            .init("i2p_outbound_quantity", "Исходящих туннелей", .number(1...16), when: "i2p_enabled"),
            .init("i2p_inbound_length", "Длина входящего туннеля", .number(0...7), when: "i2p_enabled"),
            .init("i2p_outbound_length", "Длина исходящего туннеля", .number(0...7), when: "i2p_enabled"),
            .init("i2p_inbound_length_variance", "Разброс длины входящих туннелей", .number(-7...7), when: "i2p_enabled"),
            .init("i2p_outbound_length_variance", "Разброс длины исходящих туннелей", .number(-7...7), when: "i2p_enabled"),
        ]),
    ])

    private static let speed = Self("Скорость", "speedometer", [
        .init("Общие ограничения",
              note: "Значение 0 снимает ограничение скорости.", [
            .init("dl_limit", "Скорость загрузки", .number(0...2097151, unit: "КиБ/с", scale: 1024)),
            .init("up_limit", "Скорость отдачи", .number(0...2097151, unit: "КиБ/с", scale: 1024)),
        ]),
        .init("Альтернативные ограничения",
              note: "Значение 0 снимает ограничение скорости.", [
            .init("alt_dl_limit", "Альтернативная загрузка", .number(0...2097151, unit: "КиБ/с", scale: 1024)),
            .init("alt_up_limit", "Альтернативная отдача", .number(0...2097151, unit: "КиБ/с", scale: 1024)),
        ]),
        .init("Расписание",
              note: "Используется местное время сервера.", [
            .init("scheduler_enabled", "Включать альтернативные лимиты по расписанию"),
            .init("schedule_from_hour", "Начало", .clock, when: "scheduler_enabled"),
            .init("schedule_to_hour", "Окончание", .clock, when: "scheduler_enabled"),
            .init("scheduler_days", "Дни", .choice([
                    .init("0", "Каждый день"),
                    .init("1", "По будням"),
                    .init("2", "По выходным"),
                    .init("3", "Понедельник"),
                    .init("4", "Вторник"),
                    .init("5", "Среда"),
                    .init("6", "Четверг"),
                    .init("7", "Пятница"),
                    .init("8", "Суббота"),
                    .init("9", "Воскресенье")
                ]), when: "scheduler_enabled"),
        ]),
        .init("Применение ограничений", [
            .init("limit_utp_rate", "Ограничивать трафик μTP"),
            .init("limit_tcp_overhead", "Учитывать служебный трафик"),
            .init("limit_lan_peers", "Ограничивать пиры в локальной сети"),
        ]),
    ])

    private static let bitTorrent = Self("BitTorrent", "arrow.triangle.branch", [
        .init("Поиск пиров", [
            .init("dht", "Распределённая хеш-таблица (DHT)"),
            .init("pex", "Обмен пирами (PeX)"),
            .init("lsd", "Поиск пиров в локальной сети (LSD)"),
            .init("encryption", "Шифрование соединений", .choice([
                    .init("0", "Разрешать"),
                    .init("1", "Требовать"),
                    .init("2", "Отключить")
                ])),
            .init("anonymous_mode", "Анонимный режим"),
        ]),
        .init("Очередь торрентов",
              note: "Значение −1 снимает ограничение.", [
            .init("max_active_checking_torrents", "Одновременных проверок", .number(-1...Int(Int32.max))),
            .init("queueing_enabled", "Использовать очередь торрентов"),
            .init("max_active_downloads", "Активных загрузок", .number(-1...Int(Int32.max)), when: "queueing_enabled"),
            .init("max_active_uploads", "Активных отдач", .number(-1...Int(Int32.max)), when: "queueing_enabled"),
            .init("max_active_torrents", "Активных торрентов всего", .number(-1...Int(Int32.max)), when: "queueing_enabled"),
            .init("dont_count_slow_torrents", "Не учитывать медленные торренты", .toggle, when: "queueing_enabled"),
            .init("slow_torrent_dl_rate_threshold", "Порог скорости загрузки", .number(1...Int(Int32.max), unit: "КиБ/с"), when: "dont_count_slow_torrents"),
            .init("slow_torrent_ul_rate_threshold", "Порог скорости отдачи", .number(1...Int(Int32.max), unit: "КиБ/с"), when: "dont_count_slow_torrents"),
            .init("slow_torrent_inactive_timer", "Время бездействия", .number(1...Int(Int32.max), unit: "с"), when: "dont_count_slow_torrents"),
        ]),
        .init("Ограничения раздачи", [
            .init("max_ratio_enabled", "Ограничить рейтинг"),
            .init("max_ratio", "Рейтинг раздачи", .ratio, when: "max_ratio_enabled"),
            .init("max_seeding_time_enabled", "Ограничить время раздачи"),
            .init("max_seeding_time", "Время раздачи", .number(0...Int(Int32.max), unit: "мин"), when: "max_seeding_time_enabled"),
            .init("max_inactive_seeding_time_enabled", "Ограничить время простоя"),
            .init("max_inactive_seeding_time", "Время простоя раздачи", .number(0...Int(Int32.max), unit: "мин"), when: "max_inactive_seeding_time_enabled"),
            .init("share_limits_mode", "Срабатывание ограничений", .choice([
                    .init("MatchAny", "Любой лимит"),
                    .init("MatchAll", "Все лимиты")
                ])),
            .init("max_ratio_act", "Действие при достижении лимита", .choice([
                    .init("0", "Остановить раздачу"),
                    .init("1", "Удалить раздачу"),
                    .init("3", "Удалить вместе с файлами"),
                    .init("2", "Включить суперсидирование")
                ])),
        ]),
        .init("Дополнительные трекеры", [
            .init("add_trackers_enabled", "Добавлять трекеры к новым раздачам"),
            .init("add_trackers", "Трекеры, по одному в строке", .lines, when: "add_trackers_enabled"),
            .init("add_trackers_from_url_enabled", "Загружать список трекеров по ссылке"),
            .init("add_trackers_url", "Адрес списка трекеров", .text, when: "add_trackers_from_url_enabled"),
        ]),
    ])

    private static let rss = Self("RSS", "dot.radiowaves.left.and.right", [
        .init("Ленты RSS", [
            .init("rss_processing_enabled", "Обрабатывать ленты RSS"),
            .init("rss_refresh_interval", "Интервал обновления лент", .number(1...Int(Int32.max), unit: "мин"), when: "rss_processing_enabled"),
            .init("rss_fetch_delay", "Задержка между запросами", .number(0...Int(Int32.max), unit: "с"), when: "rss_processing_enabled"),
            .init("rss_max_articles_per_feed", "Максимум записей на ленту", .number(1...Int(Int32.max)), when: "rss_processing_enabled"),
        ]),
        .init("Автозагрузка из RSS", [
            .init("rss_auto_downloading_enabled", "Автоматически загружать торренты из RSS"),
            .init("rss_download_repack_proper_episodes", "Загружать версии REPACK и PROPER", .toggle, when: "rss_auto_downloading_enabled"),
            .init("rss_smart_episode_filters", "Умные фильтры эпизодов", .lines, when: "rss_auto_downloading_enabled"),
        ]),
    ])

    private static let webUI = Self("Веб-интерфейс", "globe", [
        .init("Доступ к Web UI и API",
              note: "Изменение адреса, порта или HTTPS может прервать связь с Bitwing. Профиль подключения на Mac останется прежним.", [
            .init("web_ui_address", "Адрес для прослушивания", .text),
            .init("web_ui_port", "Порт веб-интерфейса", .number(1...65535)),
            .init("web_ui_upnp", "Перенаправлять порт Web UI через UPnP"),
            .init("use_https", "Использовать HTTPS"),
            .init("web_ui_https_cert_path", "Путь к сертификату", .text, when: "use_https"),
            .init("web_ui_https_key_path", "Путь к закрытому ключу", .text, when: "use_https"),
        ]),
        .init("Вход и сеансы", [
            .init("web_ui_max_auth_fail_count", "Попыток входа до блокировки", .number(0...Int(Int32.max))),
            .init("web_ui_ban_duration", "Время блокировки", .number(1...Int(Int32.max), unit: "с")),
            .init("web_ui_session_timeout", "Тайм-аут сеанса", .number(0...Int(Int32.max), unit: "с")),
            .init("web_ui_sessions_count_limit", "Лимит сеансов", .number(0...Int(Int32.max))),
        ]),
        .init("Защита веб-интерфейса", [
            .init("web_ui_clickjacking_protection_enabled", "Защита от кликджекинга"),
            .init("web_ui_csrf_protection_enabled", "Защита от подделки запросов (CSRF)"),
            .init("web_ui_secure_cookie_enabled", "Передавать cookie только через HTTPS"),
            .init("web_ui_host_header_validation_enabled", "Проверять заголовок Host"),
            .init("web_ui_domain_list", "Разрешённые домены через точку с запятой", .text, when: "web_ui_host_header_validation_enabled"),
            .init("web_ui_use_custom_http_headers_enabled", "Добавлять HTTP-заголовки к ответам"),
            .init("web_ui_custom_http_headers", "Заголовки ответа, по одному в строке", .lines, when: "web_ui_use_custom_http_headers_enabled"),
        ]),
        .init("Обратный прокси", [
            .init("web_ui_reverse_proxy_enabled", "Поддержка обратного прокси"),
            .init("web_ui_reverse_proxies_list", "Доверенные прокси через точку с запятой", .text, when: "web_ui_reverse_proxy_enabled"),
        ]),
        .init("Альтернативный интерфейс", [
            .init("alternative_webui_enabled", "Использовать альтернативный Web UI"),
            .init("alternative_webui_path", "Папка веб-интерфейса", .text, when: "alternative_webui_enabled"),
        ]),
        .init("Динамический DNS", [
            .init("dyndns_enabled", "Обновлять динамический DNS"),
            .init("dyndns_service", "Служба DNS", .choice([
                    .init("0", "DynDNS"),
                    .init("1", "NO-IP")
                ]), when: "dyndns_enabled"),
            .init("dyndns_domain", "Домен", .text, when: "dyndns_enabled"),
            .init("dyndns_username", "Логин DNS", .text, when: "dyndns_enabled"),
            .init("dyndns_password", "Новый пароль DNS", .password, when: "dyndns_enabled"),
        ]),
        .init("Поведение Web UI",
              note: "Эти параметры относятся к веб-интерфейсу qBittorrent.", [
            .init("locale", "Язык qBittorrent", .choice([
                    .init("ru", "Русский"),
                    .init("en", "Английский")
                ])),
            .init("refresh_interval", "Интервал обновления Web UI", .number(100...Int(Int32.max), unit: "мс")),
            .init("confirm_torrent_deletion", "Подтверждать удаление торрентов"),
            .init("delete_torrent_content_files", "По умолчанию удалять файлы вместе с торрентом"),
            .init("confirm_torrent_recheck", "Подтверждать перепроверку"),
            .init("confirm_remove_all_tags", "Подтверждать удаление всех меток"),
            .init("confirm_remove_tracker_from_all_torrents", "Подтверждать удаление трекера из всех раздач"),
            .init("status_bar_external_ip", "Показывать внешний IP в строке состояния"),
        ]),
    ])

    private static let advanced = Self("Расширенные", "gearshape.2", [
        .init("qBittorrent",
              note: "Некоторые параметры вступают в силу после перезапуска qBittorrent на сервере.", [
            .init("app_instance_name", "Имя экземпляра qBittorrent", .text),
            .init("resume_data_storage_type", "Хранение данных возобновления", .choice([
                    .init("Legacy", "Файлы fastresume"),
                    .init("SQLite", "База SQLite")
                ])),
            .init("torrent_content_remove_option", "Способ удаления файлов", .choice([
                    .init("Delete", "Удалять навсегда"),
                    .init("MoveToTrash", "В Корзину, если возможно")
                ])),
            .init("memory_working_set_limit", "Лимит оперативной памяти", .number(0...Int(Int32.max), unit: "МиБ")),
            .init("save_resume_data_interval", "Сохранение данных возобновления", .number(0...Int(Int32.max), unit: "мин")),
            .init("save_statistics_interval", "Сохранение статистики", .number(0...Int(Int32.max), unit: "мин")),
            .init("torrent_file_size_limit", "Предельный размер .torrent", .number(1...2047, unit: "МиБ", scale: 1048576)),
            .init("recheck_completed_torrents", "Перепроверять завершённые загрузки"),
            .init("start_paused", "Запускать сеанс приостановленным"),
            .init("shutdown_timeout", "Тайм-аут завершения работы", .number(-1...Int(Int32.max), unit: "с")),
            .init("mark_of_the_web", "Помечать файлы как скачанные из интернета"),
        ]),
        .init("Сетевой интерфейс", [
            .init("current_network_interface", "Интерфейс на сервере", .interface),
            .init("current_interface_address", "Привязка к IP-адресу", .address),
            .init("resolve_peer_host_names", "Определять имена узлов пиров"),
            .init("resolve_peer_countries", "Определять страны пиров"),
            .init("reannounce_when_address_changed", "Повторять анонс при изменении адреса или порта"),
            .init("enable_embedded_tracker", "Включить встроенный трекер"),
            .init("embedded_tracker_port", "Порт встроенного трекера", .number(1...65535), when: "enable_embedded_tracker"),
            .init("embedded_tracker_port_forwarding", "Перенаправлять порт встроенного трекера", .toggle, when: "enable_embedded_tracker"),
        ]),
        .init("Журнал событий", [
            .init("performance_warning", "Записывать предупреждения о производительности"),
            .init("file_log_enabled", "Записывать журнал в файл"),
            .init("file_log_path", "Папка журнала", .text, when: "file_log_enabled"),
            .init("file_log_backup_enabled", "Архивировать журнал при достижении лимита", .toggle, when: "file_log_enabled"),
            .init("file_log_max_size", "Максимальный размер журнала", .number(1...1024000, unit: "КиБ"), when: "file_log_backup_enabled"),
            .init("file_log_delete_old", "Удалять старые журналы", .toggle, when: "file_log_enabled"),
            .init("file_log_age", "Хранить журналы", .number(1...365), when: "file_log_delete_old"),
            .init("file_log_age_type", "Единица времени", .choice([
                    .init("0", "Дни"),
                    .init("1", "Месяцы"),
                    .init("2", "Годы")
                ]), when: "file_log_delete_old"),
        ]),
        .init("Поиск на сервере", [
            .init("store_search_jobs", "Сохранять поисковые запросы"),
            .init("store_search_job_results", "Сохранять результаты поиска", .toggle, when: "store_search_jobs"),
        ]),
        .init("libtorrent · Диск и память", [
            .init("bdecode_depth_limit", "Предел вложенности Bencode", .number(1...Int(Int32.max))),
            .init("bdecode_token_limit", "Лимит элементов Bencode", .number(1...Int(Int32.max))),
            .init("async_io_threads", "Потоков асинхронного ввода-вывода", .number(1...Int(Int32.max))),
            .init("hashing_threads", "Потоков хеширования", .number(1...Int(Int32.max))),
            .init("file_pool_size", "Размер пула файлов", .number(1...Int(Int32.max))),
            .init("checking_memory_use", "Память для проверки торрентов", .number(0...1024, unit: "МиБ")),
            .init("disk_cache", "Дисковый кеш", .number(-1...Int(Int32.max), unit: "МиБ")),
            .init("disk_cache_ttl", "Срок хранения кеша", .number(0...Int(Int32.max), unit: "с")),
            .init("disk_queue_size", "Размер дисковой очереди", .number(1...2097151, unit: "КиБ", scale: 1024)),
            .init("disk_io_type", "Тип дискового ввода-вывода", .choice([
                    .init("0", "По умолчанию"),
                    .init("1", "Отображение в память"),
                    .init("2", "Совместимый с POSIX"),
                    .init("3", "Простой pread/pwrite"),
                    .init("4", "Pread/pwrite")
                ])),
            .init("disk_io_read_mode", "Режим чтения", .choice([
                    .init("0", "Без кеша ОС"),
                    .init("1", "С кешем ОС")
                ])),
            .init("disk_io_write_mode", "Режим записи", .choice([
                    .init("0", "Без кеша ОС"),
                    .init("1", "С кешем ОС"),
                    .init("2", "Сквозная запись")
                ])),
            .init("enable_coalesce_read_write", "Объединять операции чтения и записи"),
            .init("enable_piece_extent_affinity", "Загружать соседние части вместе"),
            .init("enable_upload_suggestions", "Предлагать части для отдачи"),
        ]),
        .init("libtorrent · Буферы", [
            .init("send_buffer_watermark", "Верхняя граница буфера отправки", .number(0...Int(Int32.max), unit: "КиБ")),
            .init("send_buffer_low_watermark", "Нижняя граница буфера отправки", .number(0...Int(Int32.max), unit: "КиБ")),
            .init("send_buffer_watermark_factor", "Множитель буфера отправки", .number(0...Int(Int32.max), unit: "%")),
            .init("socket_send_buffer_size", "Буфер отправки сокета", .number(0...2097151, unit: "КиБ", scale: 1024)),
            .init("socket_receive_buffer_size", "Буфер приёма сокета", .number(0...2097151, unit: "КиБ", scale: 1024)),
            .init("socket_backlog_size", "Очередь входящих соединений", .number(0...Int(Int32.max))),
            .init("request_queue_size", "Размер очереди запросов", .number(1...Int(Int32.max))),
            .init("max_outstanding_block_requests", "Максимум ожидающих запросов блоков", .number(1...Int(Int32.max))),
        ]),
        .init("libtorrent · Соединения", [
            .init("connection_speed", "Новых соединений в секунду", .number(0...Int(Int32.max))),
            .init("seeding_outgoing_connections", "Исходящие соединения при раздаче"),
            .init("outgoing_ports_min", "Первый исходящий порт", .number(0...65535)),
            .init("outgoing_ports_max", "Последний исходящий порт", .number(0...65535)),
            .init("upnp_lease_duration", "Срок аренды UPnP", .number(0...Int(Int32.max), unit: "с")),
            .init("peer_tos", "Класс обслуживания пиров (ToS)", .number(0...255)),
            .init("utp_tcp_mixed_mode", "Баланс TCP и μTP", .choice([
                    .init("0", "Приоритет TCP"),
                    .init("1", "Пропорционально пирам")
                ])),
            .init("hostname_cache_ttl", "Срок хранения имён хостов в кеше", .number(0...Int(Int32.max), unit: "с")),
            .init("idn_support_enabled", "Международные доменные имена (IDN)"),
            .init("enable_multi_connections_from_same_ip", "Несколько соединений с одного IP"),
            .init("enable_multi_connections_from_same_peer_id", "Несколько соединений с одним ID пира"),
            .init("block_peers_on_privileged_ports", "Блокировать пиры на привилегированных портах"),
            .init("validate_https_tracker_certificate", "Проверять сертификаты HTTPS-трекеров"),
            .init("ssrf_mitigation", "Защита от подделки серверных запросов (SSRF)"),
        ]),
        .init("libtorrent · Отдача", [
            .init("upload_slots_behavior", "Слоты отдачи", .choice([
                    .init("0", "Фиксированное число"),
                    .init("1", "По скорости отдачи")
                ])),
            .init("upload_choking_algorithm", "Алгоритм выбора пиров", .choice([
                    .init("0", "По кругу"),
                    .init("1", "По скорости отдачи"),
                    .init("2", "Антилич")
                ])),
            .init("peer_turnover", "Доля заменяемых пиров", .number(0...100, unit: "%")),
            .init("peer_turnover_cutoff", "Порог замены пиров", .number(0...100, unit: "%")),
            .init("peer_turnover_interval", "Интервал замены пиров", .number(0...3600, unit: "с")),
        ]),
        .init("libtorrent · Анонсы", [
            .init("announce_to_all_trackers", "Анонсировать всем трекерам уровня"),
            .init("announce_to_all_tiers", "Анонсировать на всех уровнях"),
            .init("announce_ip", "IP-адрес для анонса", .text),
            .init("announce_port", "Порт для анонса", .number(0...65535)),
            .init("max_concurrent_http_announces", "Параллельных HTTP-анонсов", .number(1...Int(Int32.max))),
            .init("stop_tracker_timeout", "Тайм-аут остановки трекера", .number(0...Int(Int32.max), unit: "с")),
            .init("dht_bootstrap_nodes", "Начальные узлы DHT", .text),
            .init("webtorrent_stun_server", "Сервер STUN для WebTorrent", .text),
        ]),
    ])
}
