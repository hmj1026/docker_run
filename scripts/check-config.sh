#!/usr/bin/env bash
# 設定檔守門檢查：compose 語法、掛載、ini 一致性、CVE 緩解、mysql 權限、CRLF、文件連結、nginx -t
# 用法: bash scripts/check-config.sh [檢查函式名...]（預設全部，例: check_doc_links）

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

FAILED=0

pass() { echo "PASS  $1"; }
skip() { echo "SKIP  $1 ($2)"; }
fail() { echo "FAIL  $1"; FAILED=1; }

# 需要的工具: need_tools <檢查名稱> <工具...>
# 本機缺少時略過；CI 缺少時視為失敗，否則檢查從未執行仍會顯示 PASS
need_tools() {
  local name="$1" tool
  shift
  for tool in "$@"; do
    if command -v "${tool}" >/dev/null 2>&1; then continue; fi
    if [ -n "${CI:-}" ]; then fail "${name} (CI 缺少 ${tool})"; else skip "${name}" "${tool} 不可用"; fi
    return 1
  done
}

# 1. docker compose config：以 .env.example 檢查（與 CI 相同）；本機有 .env 時一併檢查
#    未定義的變數 Compose 只會警告並代入空字串，故有任何輸出即視為失敗
check_compose() {
  local name file out rc
  need_tools "docker compose config" docker || return 0
  for file in .env.example .env; do
    [ -f "${file}" ] || continue
    name="docker compose config (${file})"
    rc=0
    out="$(COMPOSE_PROFILES='*' docker compose --env-file "${file}" config -q 2>&1)" || rc=$?
    if [ "${rc}" -eq 0 ] && [ -z "${out}" ]; then
      pass "${name}"
    else
      fail "${name}"
      echo "${out}" | sed -E 's/^time="[^"]*" /      /; s/^([^ ])/      \1/' | sort -u
    fi
  done
}

# 取得 ini 內某 key 的有效值（最後一次賦值；忽略註解與 CR）
ini_value() {
  local file="$1" key="$2"
  tr -d '\r' < "${file}" \
    | awk -v k="${key}" '
        /^[[:space:]]*;/ { next }
        {
          line = $0
          sub(/[[:space:]]*;.*$/, "", line)
          n = index(line, "=")
          if (n == 0) next
          name = substr(line, 1, n - 1); gsub(/[[:space:]]/, "", name)
          if (name == k) { v = substr(line, n + 1); gsub(/^[[:space:]]+|[[:space:]]+$/, "", v); last = v; found = 1 }
        }
        END { if (found) print last }'
}

# 2. ini 各版本一致
check_ini_parity() {
  local key ini value ver first mismatch
  for key in opcache.revalidate_freq opcache.enable; do
    local name="ini parity ${key}"
    local -a lines=()
    first=""; mismatch=0
    for ini in php/php*/php.ini; do
      value="$(ini_value "${ini}" "${key}")"
      [ -n "${value}" ] || continue
      ver="$(basename "$(dirname "${ini}")")"
      lines+=("${ver}=${value}")
      if [ -z "${first}" ]; then first="${value}"; fi
      if [ "${value}" != "${first}" ]; then mismatch=1; fi
    done
    if [ "${#lines[@]}" -eq 0 ]; then
      fail "${name} (各版本皆未定義，此項檢查無作用)"
    elif [ "${mismatch}" -eq 0 ]; then
      pass "${name} (${first})"
    else
      fail "${name}"
      printf '      %s\n' "${lines[@]}"
    fi
  done
}

# 3. mysql 設定檔不可 world-writable
check_mysql_perm() {
  local name="mysql conf.d 非 world-writable" f bad=0
  for f in mysql/conf.d/*.cnf mysql/mariadb101/conf.d/*.cnf; do
    [ -e "${f}" ] || continue
    # 用 find 而非 stat：GNU 與 BSD/macOS 的 stat 參數不同
    if [ -n "$(find "${f}" -perm -002)" ]; then
      echo "      ${f} 為 world-writable (mysqld 會忽略；執行 make preflight)"
      bad=1
    fi
  done
  if [ "${bad}" -eq 0 ]; then pass "${name}"; else fail "${name}"; fi
}

# 4. 不得含 CRLF。.gitattributes 已讓索引一律為 LF；此處擋下工作目錄中的 CRLF（WSL 編輯器寫入後 bash 會直接出錯）
check_crlf() {
  local name="無 CRLF 換行" out
  out="$(git ls-files --eol | grep -E '^i/(crlf|mixed)|[[:space:]]w/(crlf|mixed)' || true)"
  if [ -z "${out}" ]; then
    pass "${name}"
  else
    fail "${name} (修正: sed -i 's/\r$//' <檔案>，再 git add --renormalize <檔案>)"
    echo "${out}" | sed 's/^/      /'
  fi
}

# 5. nginx -t（容器運行中才執行）
check_nginx() {
  local name="nginx -t" out
  need_tools "${name}" docker || return 0
  # 先存入變數：pipefail 下 grep -q 提早結束會讓運行中的 nginx 偶爾被誤判為未運行
  out="$(docker compose ps --status running --services 2>/dev/null || true)"
  if ! grep -qx nginx <<< "${out}"; then
    skip "${name}" "nginx 容器未運行"
    return
  fi
  if out="$(docker compose exec -T nginx nginx -t 2>&1)"; then
    pass "${name}"
  else
    fail "${name}"
    echo "${out}" | sed 's/^/      /'
  fi
}

# 6. docker daemon default-address-pools（僅警告：缺少時自訂 network 可能耗盡預設位址池）
check_daemon_pools() {
  local name="docker daemon default-address-pools" f="/etc/docker/daemon.json"
  if [ ! -r "${f}" ]; then
    skip "${name}" "${f} 不可讀或不存在"
    return
  fi
  if grep -q 'default-address-pools' "${f}"; then
    pass "${name}"
  else
    echo "WARN  ${name} 未設定 (範本: docs/docker/daemon.json.example，說明見 docs/TEST_GUIDE.md)"
  fi
}

# 7. 掛載 /var/www/www.posdev 的服務，子掛載集合須一致（掛載只寫在 docker-compose.web-root.yml）
#    且同一服務內父目錄須先於子目錄掛載（否則父掛載會遮蔽子掛載）
check_web_mounts() {
  local name="web root 掛載一致與順序" out
  need_tools "${name}" docker jq || return 0
  # 以 .env.example 補齊變數，結果不受本機 .env 缺漏影響；'*' 納入 php84 等 profile 服務
  out="$(COMPOSE_PROFILES='*' docker compose --env-file .env.example config --format json 2>/dev/null | jq -r '
    def web: map(select(startswith("/var/www/www.posdev/"))) | sort;
    [.services | to_entries[] | {k: .key, t: [.value.volumes[]?.target]}] as $svcs
    | ($svcs | map(select(.t | index("/var/www/www.posdev")))) as $web
    | ($web | map(.t | web) | add | unique) as $all
    | ($web[] | . as $s | ($all - ($s.t | web))[] | "missing \($s.k): \(.) (掛載只能寫在 docker-compose.web-root.yml，不可加在個別服務)"),
      ($svcs[] | . as $s | range(0; $s.t | length) as $i | range($i + 1; $s.t | length) as $j
        | select($s.t[$i] | startswith($s.t[$j] + "/"))
        | "order \($s.k): \($s.t[$i]) 掛載於父目錄 \($s.t[$j]) 之前 (父目錄須先掛載)")
  ')" || { fail "${name}"; echo "      docker compose config 失敗"; return; }
  if [ -z "${out}" ]; then
    pass "${name}"
  else
    fail "${name}"
    echo "${out}" | sed 's/^/      /'
  fi
}

# 8. CVE-2026-109618 / 109619（背景見 docs/VERSION_REFERENCE.md）
#    官方映像：php.ini 與 FPM pool 都要有緩解值；仍受維護的版本另須固定在已修補的 patch 版以上
check_php_cve() {
  local name="CVE-2026-109618/109619 緩解與修補版本" bad=0 dir kv key want flag file series min got
  for dir in php/php*; do
    [ -f "${dir}/php.ini" ] || continue
    for kv in memory_limit=-1 post_max_size=32M upload_max_filesize=30M session.upload_progress.enabled=0; do
      key="${kv%%=*}"; want="${kv#*=}"
      got="$(ini_value "${dir}/php.ini" "${key}")"
      if [ "${got}" != "${want}" ]; then
        echo "      ${dir}/php.ini: ${key} = ${got:-<未設定>}，須為 ${want}"
        bad=1
      fi
      flag="php_admin_value[${key}] = ${want}"
      if [ "${want}" = "0" ]; then flag="php_admin_flag[${key}] = off"; fi
      if ! grep -qF "echo \"${flag}\"" "${dir}/Dockerfile"; then
        echo "      ${dir}/Dockerfile: FPM pool 缺少 ${flag}"
        bad=1
      fi
    done
  done
  while read -r file series min; do
    got="$(sed -nE 's/^(FROM php:|ARG PHP_PKG_VERSION=)([0-9.]+)-.*/\2/p' "${file}")"
    case "${got}" in
      "${series}".*) if [ "${got##*.}" -ge "${min}" ]; then continue; fi ;;
    esac
    echo "      ${file}: PHP ${got:-<未知>}，須固定為 ${series}.${min} 以上"
    bad=1
  done <<'PATCHED'
php/php82/Dockerfile 8.2 35
php/php83/Dockerfile 8.3 36
php/php84/Dockerfile 8.4 27
php/php84vm1/Dockerfile 8.4 27
php/php85/Dockerfile 8.5 12
PATCHED
  if [ "${bad}" -eq 0 ]; then pass "${name}"; else fail "${name}"; fi
}

# 9. 版控檔案引用的 docs/ 路徑與 Markdown 相對連結必須存在
check_doc_links() {
  local name="文件連結有效" bad=0 file line ref target
  while IFS=: read -r file line ref; do
    case "${ref}" in
      *://*|"](mailto:"*) continue ;;
      "]("*) ref="${ref#"]("}"; target="$(dirname "${file}")/${ref}" ;;
      *) target="${ref}" ;;
    esac
    if [ ! -e "${target}" ]; then
      echo "      ${file}:${line} 指向不存在的 ${ref}"
      bad=1
    fi
  done < <(
    git grep -noE 'docs/[A-Za-z0-9_./-]+\.(md|example)'
    git grep -noE '\]\([^)#[:space:]]+' -- '*.md'
  )
  if [ "${bad}" -eq 0 ]; then pass "${name}"; else fail "${name}"; fi
}

# 10. 設定必須真的生效。寫了卻沒有任何東西讀取的設定，修改時不會有錯誤，也不會有作用
check_settings_used() {
  local name="設定皆有作用" bad=0 key file svc script
  while read -r key; do
    if git grep -qE '[$][({]?'"${key}"'([^A-Za-z0-9_]|$)' -- 'docker-compose*.yml' Makefile make scripts; then continue; fi
    echo "      .env.example: ${key} 沒有被 Compose、Makefile 或 scripts/ 讀取，請移除或接上"
    bad=1
  done < <(sed -nE 's/^([A-Z][A-Z0-9_]*)=.*/\1/p' .env.example)

  while IFS=: read -r file key; do
    if grep -qE '[$][{]?'"${key}"'([^A-Za-z0-9_]|$)' "${file}"; then continue; fi
    echo "      ${file}: ARG ${key} 宣告後未使用，請移除；PHP 設定寫在同目錄的 php.ini"
    bad=1
  done < <(git grep -oE '^ARG [A-Za-z0-9_]+' -- '*Dockerfile' | sed 's/:ARG /:/')

  if need_tools "${name} (容器內腳本)" docker jq; then
    while read -r svc script key; do
      echo "      docker-compose.yml: ${svc} 的 environment 缺少 ${key}，scripts/${script} 會一直使用預設值"
      bad=1
    done < <(container_script_env_gaps)
  fi
  if [ "${bad}" -eq 0 ]; then pass "${name}"; else fail "${name}"; fi
}

# 列出「掛載到容器的 scripts/*.sh 讀取、但該服務 environment 未傳入」的變數: <服務> <腳本> <變數>
container_script_env_gaps() {
  local svc script env key
  while IFS=$'\t' read -r svc script env; do
    while read -r key; do
      if grep -qE "^[[:space:]]*(local |export )?${key}=" "scripts/${script}"; then continue; fi
      case ",${env}," in *",${key},"*) ;; *) echo "${svc} ${script} ${key}" ;; esac
    done < <(grep -oE '\$\{[A-Z][A-Z0-9_]*' "scripts/${script}" | sed 's/^..//' | sort -u)
  done < <(COMPOSE_PROFILES='*' docker compose --env-file .env.example config --format json 2>/dev/null | jq -r '
    .services | to_entries[] | . as $s | .value.volumes[]?
    | select((.source // "") | test("/scripts/[^/]+\\.sh$"))
    | [$s.key, (.source | split("/") | last), (($s.value.environment // {}) | keys | join(","))] | @tsv')
}

# 11. 腳本一律以 bash 執行，不依賴執行權限（WSL 掛載常設 core.fileMode=false，chmod +x 不會進版控）
#     唯一例外是 git hook：缺少執行權限時 git 會直接略過，不會報錯
check_script_invocation() {
  local name="腳本執行方式" out bad=0
  out="$(git grep -nE '(^[[:space:]]*|@|[;&|(][[:space:]]*|用法: |Usage: )(\./)?scripts/[A-Za-z0-9_-]+\.sh([[:space:]]|$)' -- Makefile make scripts '*.md' || true)"
  if [ -n "${out}" ]; then
    echo "${out}" | sed -E 's/^([^:]+:[0-9]+):.*/      \1: 直接執行 scripts\/*.sh 會得到 Permission denied，請改為 bash scripts\/.../'
    bad=1
  fi
  out="$(git ls-files -s .githooks | grep -v '^100755' || true)"
  if [ -n "${out}" ]; then
    echo "${out}" | awk '{ print "      " $4 ": 沒有執行權限，git 會略過此 hook。修正: git update-index --chmod=+x " $4 }'
    bad=1
  fi
  if [ "${bad}" -eq 0 ]; then pass "${name}"; else fail "${name}"; fi
}

# 12. 映像內下載的項目須固定版本，否則上游更新後會在下次重建時才失敗
check_pinned_downloads() {
  local name="映像下載項目固定版本" out
  out="$(git grep -nE 'pecl install [A-Za-z_]+([[:space:]]|$)|^FROM [^:@[:space:]]+([[:space:]]|$)|--from=[a-z]+/?[a-z]*[[:space:]]|:latest([[:space:]]|$)' -- '*Dockerfile' || true)"
  if [ -z "${out}" ]; then
    pass "${name}"
  else
    fail "${name}"
    echo "${out}" | sed -E 's/^([^:]+:[0-9]+):(.*)/      \1: 未固定版本「\2」，請寫明版本，例: pecl install xdebug-3.4.7/'
  fi
}

# 13. 公開儲存庫不寫專案識別名稱：實際名稱放 .env，範例一律用 myproject
#     基準值是仍在使用、無法移除的既有次數（外部腳本的環境變數、對齊 PROD 的 pool、憑證網域），只能減少
PRIVATE_NAME='zd[p]os' # 中括號讓這一行不會符合自己
PRIVATE_NAME_BASELINE=21
check_private_names() {
  local name="未新增專案識別名稱" count
  count="$(git grep -hoiE "${PRIVATE_NAME}" | wc -l | tr -d ' ')"
  if [ "${count}" -eq "${PRIVATE_NAME_BASELINE}" ]; then
    pass "${name} (既有 ${count} 處)"
  elif [ "${count}" -lt "${PRIVATE_NAME_BASELINE}" ]; then
    fail "${name}：已減為 ${count} 處，請把 scripts/check-config.sh 的 PRIVATE_NAME_BASELINE 改為 ${count}"
  else
    fail "${name}：${count} 處，超過基準 ${PRIVATE_NAME_BASELINE}。請把名稱移到 .env，範例改用 myproject；目前位置:"
    git grep -nioE "${PRIVATE_NAME}[A-Za-z0-9_-]*" | sed 's/^/      /'
  fi
}

if [ "$#" -eq 0 ]; then
  set -- check_compose check_web_mounts check_settings_used check_ini_parity check_php_cve check_pinned_downloads check_mysql_perm \
    check_crlf check_script_invocation check_private_names \
    check_doc_links check_nginx check_daemon_pools
fi
DONE=0
for check in "$@"; do "${check}"; DONE=$((DONE + 1)); done
# bash 遇到展開錯誤會放棄整個迴圈但繼續往下執行，須確認每項檢查都跑完
if [ "${DONE}" -ne "$#" ]; then fail "只完成 ${DONE}/$# 項檢查，檢查腳本本身出錯"; fi

if [ "${FAILED}" -ne 0 ]; then
  echo "結果: FAIL"
  exit 1
fi
echo "結果: PASS"
