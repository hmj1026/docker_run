# Docker 最佳實務審查：未處理項目

來源為 2026-03-23 的審查，已修正的項目不再列出。前提：本地開發環境，以相容 PHP 5.6 / 7.4 為優先。

## 待改善

1. PHP 映像未宣告 `USER`，容器以 root 啟動。改為非 root 前，需先驗證大量 bind mount 的權限行為（entrypoint 目前依賴 root 執行 `chown` / `chmod`）。
2. `composer:2.8` / `composer:2.9` 只固定到 minor；多數 `apt-get install` 未加 `--no-install-recommends`。

## 可接受的例外（僅限本地開發）

- PHP 映像為單階段，內含 Composer、PHPUnit、Xdebug。若要用於開發以外的用途，需先拆出 runtime target。
- PHP 5.6 / 7.4 使用 EOL 的 Debian 基底與 archived 套件來源，不再有安全更新，避免任何 production 用途。
- MySQL 允許空的 root 密碼（僅綁 loopback），不得沿用到共用或 production-like 環境。
