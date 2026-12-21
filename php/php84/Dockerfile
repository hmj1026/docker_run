# ================================================
# PHP 8.4 Dockerfile for POS
# 基於 Debian Bookworm
# ================================================
# 固定 8.4.27：已含 CVE-2026-109618 / CVE-2026-109619 修補 (php.net 2026-10-21)
FROM php:8.4.27-fpm-bookworm

# 設定環境變數
ARG PHP_MEMORY_LIMIT=-1
ARG PHP_UPLOAD_MAX_FILESIZE=30M
ARG PHP_POST_MAX_SIZE=32M
ARG PHP_MAX_EXECUTION_TIME=300
ARG PHP_TIMEZONE=Asia/Taipei

# 設定工作目錄
WORKDIR /var/www

# ================================================
# 安裝系統依賴
# ================================================
RUN apt-get update && apt-get install -y \
    libfreetype6-dev \
    libjpeg62-turbo-dev \
    libpng-dev \
    libxml2-dev \
    libzip-dev \
    zlib1g-dev \
    libicu-dev \
    libonig-dev \
    g++ \
    git \
    unzip \
    python3 \
    default-mysql-client \
    && rm -rf /var/lib/apt/lists/*

# ================================================
# PCRE2 對齊 PROD vm1 (libpcre2 10.49)
# 官方映像內建舊版 PCRE2，須以外部 PCRE2 重編 PHP；升級 vm1 的 libpcre2 後同步改版號
# ================================================
ARG PCRE2_VERSION=10.49
ARG PCRE2_SHA256=929f0b20e62879252a15886b06c89f1edef61a363cbd5826fb041080a5e557ae

RUN apt-get update && apt-get install -y --no-install-recommends \
        libargon2-dev libcurl4-openssl-dev libonig-dev libreadline-dev libsodium-dev \
        libsqlite3-dev libssl-dev libxml2-dev zlib1g-dev \
    && rm -rf /var/lib/apt/lists/* \
    && curl -fsSL -o /tmp/pcre2.tar.gz "https://github.com/PCRE2Project/pcre2/releases/download/pcre2-${PCRE2_VERSION}/pcre2-${PCRE2_VERSION}.tar.gz" \
    && echo "${PCRE2_SHA256}  /tmp/pcre2.tar.gz" | sha256sum -c - \
    && tar -xzf /tmp/pcre2.tar.gz -C /tmp \
    && cd "/tmp/pcre2-${PCRE2_VERSION}" \
    && ./configure --prefix=/usr/local --enable-jit \
    && make -j"$(nproc)" && make install && ldconfig \
    && rm -rf /tmp/pcre2* \
    && docker-php-source extract && cd /usr/src/php \
    && CFLAGS="$PHP_CFLAGS" CPPFLAGS="$PHP_CPPFLAGS" LDFLAGS="$PHP_LDFLAGS" ./configure \
        --build="$(dpkg-architecture --query DEB_BUILD_GNU_TYPE)" \
        --sysconfdir=/usr/local/etc \
        --with-config-file-path=/usr/local/etc/php \
        --with-config-file-scan-dir=/usr/local/etc/php/conf.d \
        --enable-option-checking=fatal --with-mhash --with-pic \
        --enable-mbstring --enable-mysqlnd --with-password-argon2 --with-sodium=shared \
        --with-pdo-sqlite=/usr --with-sqlite3=/usr --with-curl --with-iconv --with-openssl \
        --with-readline --with-zlib --disable-phpdbg --with-libdir="lib/$(dpkg-architecture --query DEB_BUILD_MULTIARCH)" \
        --disable-cgi --enable-fpm --with-fpm-user=www-data --with-fpm-group=www-data \
        --with-external-pcre=/usr/local \
    && make -j"$(nproc)" && make install \
    && cd / && docker-php-source delete \
    && php -r 'exit(str_starts_with(PCRE_VERSION, getenv("PCRE2_VERSION")) ? 0 : 1);'

# ================================================
# 安裝 PHP 擴展
# ================================================
# GD 圖形處理
RUN docker-php-ext-configure gd --with-freetype --with-jpeg \
    && docker-php-ext-install -j$(nproc) gd

# 資料庫擴展
RUN docker-php-ext-install mysqli pdo pdo_mysql

# 其他常用擴展
RUN docker-php-ext-install \
    mbstring \
    opcache \
    xml \
    zip \
    bcmath \
    calendar \
    exif \
    gettext \
    sockets \
    intl

# ================================================
# 安裝 Xdebug 3.5.3 (支援 PHP 8.4)
# 用於程式碼覆蓋率報告 (phpunit --coverage-*)
# ================================================
RUN pecl install xdebug-3.5.3 && \
    docker-php-ext-enable xdebug

RUN echo "xdebug.mode=coverage" >> /usr/local/etc/php/conf.d/docker-php-ext-xdebug.ini && \
    echo "xdebug.start_with_request=no" >> /usr/local/etc/php/conf.d/docker-php-ext-xdebug.ini

# ================================================
# 安裝 Composer 2.9 (最新穩定版)
# ================================================
COPY --from=composer:2.9 /usr/bin/composer /usr/local/bin/composer

# ================================================
# 安裝 PHPUnit 13.4.5 (固定版本；13.4.3 受 CVE-2026-119193 影響，composer audit 會擋下)
# 安裝到 /opt/composer，讓非 root (HOST_UID) 執行時也能使用
# ================================================
ENV COMPOSER_HOME=/opt/composer
RUN composer global require phpunit/phpunit:13.4.5 --no-interaction --prefer-dist && \
    ln -s /opt/composer/vendor/bin/phpunit /usr/local/bin/phpunit && \
    chmod -R a+rX /opt/composer

# 測試用暫存工作目錄（php84 服務將 HOME / COMPOSER_HOME 指向此處）
RUN mkdir -p /work && chmod 1777 /work

# ================================================
# 配置 PHP-FPM
# ================================================
# 複製 php.ini
COPY php.ini /usr/local/etc/php/php.ini

# 配置 PHP-FPM Pool
RUN echo "[www]" > /usr/local/etc/php-fpm.d/zz-docker.conf && \
    echo "listen = 0.0.0.0:9000" >> /usr/local/etc/php-fpm.d/zz-docker.conf && \
    echo "pm = dynamic" >> /usr/local/etc/php-fpm.d/zz-docker.conf && \
    echo "pm.max_children = 50" >> /usr/local/etc/php-fpm.d/zz-docker.conf && \
    echo "pm.start_servers = 10" >> /usr/local/etc/php-fpm.d/zz-docker.conf && \
    echo "pm.min_spare_servers = 5" >> /usr/local/etc/php-fpm.d/zz-docker.conf && \
    echo "pm.max_spare_servers = 20" >> /usr/local/etc/php-fpm.d/zz-docker.conf && \
    echo "pm.max_requests = 500" >> /usr/local/etc/php-fpm.d/zz-docker.conf && \
    echo "; CVE-2026-109618/109619 緩解：pool 層級鎖定，應用程式無法 ini_set 覆寫" >> /usr/local/etc/php-fpm.d/zz-docker.conf && \
    echo "php_admin_value[memory_limit] = -1" >> /usr/local/etc/php-fpm.d/zz-docker.conf && \
    echo "php_admin_value[post_max_size] = 32M" >> /usr/local/etc/php-fpm.d/zz-docker.conf && \
    echo "php_admin_value[upload_max_filesize] = 30M" >> /usr/local/etc/php-fpm.d/zz-docker.conf && \
    echo "php_admin_flag[session.upload_progress.enabled] = off" >> /usr/local/etc/php-fpm.d/zz-docker.conf

# 建立日誌目錄
RUN mkdir -p /var/log/php && \
    chown -R www-data:www-data /var/log/php

# ================================================
# 設定權限
# ================================================
RUN chown -R www-data:www-data /var/www

# 暴露 PHP-FPM PORT
EXPOSE 9000

# 啟動 PHP-FPM (前台模式)
CMD ["php-fpm", "-F"]
