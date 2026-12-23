# 測試指南

逐版本建置並驗證 PHP / Composer / PHPUnit：`bash scripts/test-versions.sh [版本...]`。

## PHP 8.4 並行測試與測試資料庫

php84 容器與主環境（php 服務）並行運作，互不影響；測試資料庫與開發資料庫隔離。

- 指令：`make help` 的「測試環境」區塊。例：`make php84-test SUITE=unit WORKTREE=<worktree 路徑>`。
- 腳本用法：`bash scripts/cexec.sh --help`、`bash scripts/test-db.sh --help`。
- 變數：`.env.example` 的「測試環境」區塊。

### php84 容器

- `PROJECTS_ROOT` 以相同的宿主機路徑掛載，worktree、`.git` 指標、`.scratch` symlink 與 `docker exec -w <宿主機路徑>` 皆可直接使用。
- `cexec.sh` 預設以 `HOST_UID:HOST_GID` 執行，避免產生 root 擁有的檔案；`php` 服務維持 root。
- 不要對測試容器使用 `--read-only` root 檔案系統：PHPUnit / composer / Yii 會寫入暫存與 assets，會直接失敗。

### 瀏覽器入口 `https://php84.posdev.test/`

- hosts 需加入 `127.0.0.1 php84.posdev.test`；新增 vhost 後需由使用者自行 reload nginx。
- 憑證錯誤時用 `bash scripts/generate-cert.sh` 重新產生（預設 SAN 已含此網域），或在 Playwright 設定 `ignoreHTTPSErrors: true`。

### 測試資料庫

- 首次使用先執行 `make test-db-init`。
- `provision-splitbill-gate-db.sh` 需要的環境變數：`make splitbill-gate-env`。

### MariaDB 10.1（正式環境 collation 對照）

正式環境為 MariaDB 10.1（`utf8` / `utf8_general_ci`），與開發用 MySQL 5.7（`utf8mb4_unicode_ci`）排序行為不同。需要驗證 collation 時：

```bash
make mariadb101-up && make test-db-init DB_HOST=mariadb101
```

### Docker daemon 位址池

自訂 network 過多時可能耗盡預設位址池。範本：`docs/docker/daemon.json.example`（`default-address-pools` + `live-restore`），套用到 `/etc/docker/daemon.json` 需重啟 Docker，請自行評估。
