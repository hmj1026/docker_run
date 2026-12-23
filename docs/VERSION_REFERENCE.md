# PHP 環境版本說明

PHP、Composer、PHPUnit、Xdebug 的版本以各 `php/php*/Dockerfile` 為準。逐版本建置並驗證：`bash scripts/test-versions.sh [版本...]`。

## 安全性：CVE-2026-109618 / CVE-2026-109619（2026-10-21）

php.net 公告兩個可未經認證遠端執行程式碼（RCE）的漏洞，影響所有處理 Web 請求的 SAPI（含 PHP-FPM）：

- CVE-2026-109618（GHSA-w8hw-w9fx-j79w）：OOM 中斷使請求資料半初始化，清理階段誤用而造成記憶體破壞。
- CVE-2026-109619（GHSA-6wmf-4rv5-p3rp）：請求擁有的內部狀態在記憶體釋放後殘留，被同一 worker 的下一個請求使用。

公告：https://www.php.net/archive/2026.php

| PHP 版本 | 狀態 |
|---------|------|
| 8.2 ~ 8.5、php84vm1 | 已修補 |
| 8.1 / 8.0 / 7.4 | 僅緩解，仍有風險：官方已 EOL；php-src 只提供 backport 原始碼分支，本專案未自行編譯 |
| 5.6 | 僅緩解，仍有風險：官方無任何修補 |

官方映像的緩解設定（`php.ini` 與 FPM pool）及最低修補版本由 `make check` 把關。php84vm1 對齊 PROD vm1 的 pool 設定，不套用緩解，只依賴修補版本。

- 上傳或 POST 超過 32M 的請求（例如大型匯入）會失敗；放寬會擴大 109618 的攻擊面。
- 緩解只阻擋已確認的攻擊路徑，並非完整修補。EOL 版本請盡量改用 8.2 以上。
- 更新後必須重建映像並重啟所有 worker：`docker compose build --no-cache --pull php && docker compose up -d`。

## 版本限制

- PHP 5.6 只能用 Composer 1.x，Packagist 已於 2025/09/01 停止支援：無法 `composer require` / `composer update`，獨立工具改用 PHAR。
- PHP 8.5 起 OPcache 已內建於核心，Dockerfile 不可再 `docker-php-ext-install opcache`。
- 8.4 / 8.5 的 php.ini 刻意移除會產生 Deprecated 或已失效的設定，勿從舊版複製回來：`mbstring.internal_encoding`、`mbstring.http_input`、`mbstring.http_output`、`log_errors_max_len`、`opcache.fast_shutdown`、`mysqli.reconnect`、`auto_detect_line_endings`，以及 `error_reporting` 的 `E_STRICT`。
- Yii 1.1 / Laravel 5.6 於 8.4 / 8.5 的相容性屬應用層問題，切換前請自行驗證。
