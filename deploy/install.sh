#!/usr/bin/env bash
#
# نصب سایت کیان بهساز روی سرور اوبونتو (۲۲.۰۴ / ۲۴.۰۴)
#
#   curl -fsSL https://raw.githubusercontent.com/ferya3/kian/claude/loving-babbage-3kd7tm/deploy/install.sh | sudo bash
#
# متغیرهای قابل تنظیم (همه اختیاری):
#   DOMAIN=kiyanbehsaz.com   دامنه‌ی سایت؛ پیش‌فرض: هر هاستی
#   APP_DIR=/var/www/kian    مسیر نصب
#   BRANCH=main              برنچ گیت
#   DB=sqlite|mysql          موتور دیتابیس؛ پیش‌فرض sqlite
#   DB_PASSWORD=...          رمز کاربر mysql (اگر DB=mysql و خالی باشد، ساخته می‌شود)
#   SSL=1                    گرفتن گواهی Let's Encrypt (نیازمند DOMAIN و DNS آماده)
#   SKIP_SYSTEM=1            پرش از نصب بسته‌های سیستمی (برای اجرای مجدد/به‌روزرسانی)
#   SKIP_FAIL2BAN=1          پرش از نصبِ fail2ban (اگر سرور به مخزنِ اوبونتو دسترسی ندارد)
#   BUNDLE=/root/kian-release-….tar.gz
#                            نصب از بسته‌ی آماده به‌جای گیت — برای سروری که به
#                            گیت‌هاب دسترسی ندارد (فیلتر). بسته را deploy/package.sh
#                            می‌سازد: کد + vendor + assetهای ساخته‌شده، پس روی
#                            سرور نه گیت لازم است، نه composer و نه npm.
#
#   به‌روزرسانی از بسته (اسکریپت هم از خودِ بسته خوانده می‌شود):
#     tar -xzOf /root/kian-release-X.tar.gz ./deploy/install.sh \
#       | sudo BUNDLE=/root/kian-release-X.tar.gz SKIP_SYSTEM=1 bash
#
# برای به‌روزرسانی، همین دستور را با SKIP_SYSTEM=1 دوباره اجرا کنید. اجرای آن از
# روی curl (نه از نسخه‌ی داخل سرور) امن‌تر است: اسکریپت داخل سرور ممکن است قدیمی
# باشد و اصلاحات بعدی — مثل گارد safe.directory گیت — را نداشته باشد.
#
set -euo pipefail

REPO="${REPO:-https://github.com/ferya3/kian.git}"
SELF_URL="${SELF_URL:-https://raw.githubusercontent.com/ferya3/kian/claude/loving-babbage-3kd7tm/deploy/install.sh}"
DEFAULT_BRANCH="claude/loving-babbage-3kd7tm"
# خالی یعنی «هرچه روی سرور هست»؛ پایین‌تر، پس از پیداشدن نصبِ قبلی، پر می‌شود
BRANCH="${BRANCH:-}"
APP_DIR="${APP_DIR:-/var/www/kian}"
DOMAIN="${DOMAIN:-}"
DB="${DB:-sqlite}"
DB_NAME="${DB_NAME:-kian}"
DB_USER="${DB_USER:-kian}"
DB_PASSWORD="${DB_PASSWORD:-}"
SSL="${SSL:-0}"
SKIP_SYSTEM="${SKIP_SYSTEM:-0}"
PHP_VERSION="${PHP_VERSION:-8.4}"
NODE_MAJOR="${NODE_MAJOR:-22}"
BUNDLE="${BUNDLE:-}"

step() { printf '\n\033[1;33m==>\033[0m \033[1m%s\033[0m\n' "$1"; }
die()  { printf '\n\033[1;31mخطا:\033[0m %s\n' "$1" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "این اسکریپت را با sudo اجرا کنید."
command -v apt-get >/dev/null || die "این اسکریپت فقط برای اوبونتو/دبیان است."

#
# apt منتظرِ قفل می‌ماند، نه اینکه فوراً شکست بخورد.
#
# به‌روزرسانیِ خودکارِ اوبونتو (unattended-upgrades) گاه‌به‌گاه همان لحظه
# apt را در دست دارد؛ بی این، نصب با «Could not get lock» می‌ایستاد و کلِ
# به‌روزرسانیِ سایت برمی‌گشت — برای گرفتنِ بسته‌ای که از قبل نصب بود.
apt-get() { command apt-get -o DPkg::Lock::Timeout=600 "$@"; }

#
# هیچ بسته‌ای حقِ پرسیدن ندارد — در هر حالت، نه فقط وقتی SKIP_SYSTEM=0 است.
#
# پیش‌تر این متغیرها فقط داخلِ «نصب بسته‌های سیستمی» تنظیم می‌شدند؛ در
# به‌روزرسانی (SKIP_SYSTEM=1) نصبِ fail2ban بی آن‌ها اجرا می‌شد و needrestart ِ
# اوبونتو پنجره‌ی «کدام سرویس‌ها راه‌اندازی مجدد شوند؟» را باز می‌کرد — پشتِ
# ‎>/dev/null، نادیده — و اسکریپت بی‌صدا روی «fail2ban» می‌ماند.
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
export NEEDRESTART_SUSPEND=1

# ---------------------------------------------------------------- بسته ----
#
# بسته پیش از هر تغییری باز و وارسی می‌شود: بسته‌ی ناقص یا خراب نباید به
# جایی برسد که کدِ سالمِ سرور را پاک کند.
BUNDLE_DIR=""
if [ -n "$BUNDLE" ]; then
    [ -f "$BUNDLE" ] || die "بسته پیدا نشد: $BUNDLE"
    step "بازکردنِ بسته: $(basename "$BUNDLE")"
    BUNDLE_DIR="$(mktemp -d)"
    tar -xzf "$BUNDLE" -C "$BUNDLE_DIR" || die "بسته باز نشد — شاید ناقص آپلود شده. دوباره بفرستید."

    for f in artisan vendor/autoload.php public/build/manifest.json RELEASE; do
        [ -e "$BUNDLE_DIR/$f" ] || die "بسته ناقص است ($f نیست). بسته را با deploy/package.sh بسازید."
    done
    sed 's/^/  /' "$BUNDLE_DIR/RELEASE"

    command -v rsync >/dev/null || apt-get install -y -qq rsync >/dev/null || die "rsync نصب نشد."
fi

# ---------------------------------------------------------------- بسته‌ها ----
if [ "$SKIP_SYSTEM" != "1" ]; then
    step "نصب بسته‌های سیستمی"

    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq ca-certificates curl git unzip gnupg software-properties-common >/dev/null

    # PHP 8.4 از مخزن ondrej
    if ! command -v "php$PHP_VERSION" >/dev/null; then
        add-apt-repository -y ppa:ondrej/php >/dev/null 2>&1 || true
        apt-get update -qq || true
    fi
    # اوبونتو ۲۴ خودش PHP 8.3 دارد ولی کتابخانه‌های سایت 8.4 می‌خواهند. اگر
    # مخزن در دسترس نبود، همین‌جا با پیامِ روشن بایستیم — نه ده خط پایین‌تر
    # با «Unable to locate package».
    apt-cache show "php$PHP_VERSION-fpm" >/dev/null 2>&1 || die "PHP $PHP_VERSION پیدا نشد: مخزنِ ppa:ondrej/php از این سرور در دسترس نیست.
  آزمایش:  curl -sI https://ppa.launchpadcontent.net | head -1
  اگر جواب نداد، DNS یا دسترسیِ بیرونیِ سرور را درست کنید و دوباره اجرا کنید."

    apt-get install -y -qq \
        "php$PHP_VERSION-fpm" "php$PHP_VERSION-cli" "php$PHP_VERSION-mbstring" \
        "php$PHP_VERSION-xml" "php$PHP_VERSION-curl" "php$PHP_VERSION-zip" \
        "php$PHP_VERSION-intl" "php$PHP_VERSION-gd" "php$PHP_VERSION-bcmath" \
        "php$PHP_VERSION-sqlite3" "php$PHP_VERSION-mysql" \
        nginx >/dev/null
    # php-intl برای تاریخ شمسی و php-gd برای پردازش تصویر لازم است.

    # Node و Composer فقط برای ساختن روی خودِ سرور؛ بسته ساخته‌شده می‌رسد
    if [ -n "$BUNDLE" ]; then :; elif ! command -v node >/dev/null || [ "$(node -v | cut -c2- | cut -d. -f1)" -lt "$NODE_MAJOR" ]; then
        curl -fsSL "https://deb.nodesource.com/setup_${NODE_MAJOR}.x" | bash - >/dev/null 2>&1
        apt-get install -y -qq nodejs >/dev/null
    fi

    # Composer
    if [ -z "$BUNDLE" ] && ! command -v composer >/dev/null; then
        curl -fsSL https://getcomposer.org/installer -o /tmp/composer-setup.php
        php /tmp/composer-setup.php --quiet --install-dir=/usr/local/bin --filename=composer
        rm -f /tmp/composer-setup.php
    fi

    if [ "$DB" = "mysql" ]; then
        apt-get install -y -qq mysql-server >/dev/null
        systemctl enable --now mysql
    fi
fi

if [ -z "$BUNDLE" ]; then
    command -v composer >/dev/null || die "composer نصب نشد."
    command -v npm >/dev/null || die "npm نصب نشد."
fi

# آنچه کدِ سایت نیست و همگام‌سازیِ بسته نباید به آن دست بزند: داده، تنظیمات،
# آپلودها، کش. --delete بی این فهرست، دیتابیس و عکس‌ها را پاک می‌کرد.
RSYNC_KEEP=(
    --exclude=/.env --exclude=/.git/ --exclude=/storage/ --exclude=/node_modules/
    --exclude=/database/database.sqlite --exclude=/database/database.sqlite-*
    --exclude=/public/storage --exclude=/public/build-next/ --exclude=/bootstrap/cache/
)

# -------------------------------------------------------------- بازگشت ----
#
# از اینجا به بعد سایتِ زنده دست می‌خورد.
#
# git reset کلِ کد را یک‌باره عوض می‌کند، ولی وابستگی و assetها و مهاجرت و
# کش دقایقی بعد می‌رسند. در آن فاصله سایت با کدِ تازه و بقیه‌ی چیزهای کهنه
# کار می‌کند — و اگر چیزی در میانه بشکند (ساختِ assets روی سرورِ کم‌حافظه،
# شبکه، مهاجرت)، اسکریپت می‌ایستد و سایت همان‌طور خراب می‌ماند.
#
# پس پیش از هر تغییر، نقطه‌ی بازگشت برمی‌داریم و یک تله می‌گذاریم: هر
# شکستی، همه‌چیز را به حالت پیش از اجرا برمی‌گرداند.
#
# فقط برای نصبِ موجود. نصبِ تازه چیزی ندارد که به آن برگردد.
ROLLBACK_DIR=""
ROLLBACK_REF=""

snapshot() {
    if [ -n "$BUNDLE" ]; then
        # بی گیت، نقطه‌ی بازگشتِ کد خودِ کد است: یک کپیِ محلی، بی داده‌ها
        [ -f "$APP_DIR/artisan" ] || return 0
        ROLLBACK_DIR="$(mktemp -d)"
        ROLLBACK_REF="$(sed -n 's/^commit: //p' "$APP_DIR/RELEASE" 2>/dev/null || true)"
        ROLLBACK_REF="${ROLLBACK_REF:-$(git -C "$APP_DIR" rev-parse HEAD 2>/dev/null || echo current)}"
        rsync -a "${RSYNC_KEEP[@]}" "$APP_DIR/" "$ROLLBACK_DIR/code/"
    else
        [ -d "$APP_DIR/.git" ] || return 0
        ROLLBACK_REF="$(git -C "$APP_DIR" rev-parse HEAD 2>/dev/null || true)"
        ROLLBACK_DIR="$(mktemp -d)"
    fi

    # assetهای ساخته‌شده و کشِ پیکربندی: هر دو پس از شکست، نیمه‌کاره می‌مانند
    [ -d "$APP_DIR/public/build" ] && cp -a "$APP_DIR/public/build" "$ROLLBACK_DIR/build"
    [ -d "$APP_DIR/bootstrap/cache" ] && cp -a "$APP_DIR/bootstrap/cache" "$ROLLBACK_DIR/cache"

    #
    # ‏.env هم، چون همین اسکریپت دست‌کاری‌اش می‌کند.
    #
    # پیام شکست می‌گفت «‎.env دست نخورده» و راست نبود.
    [ -f "$APP_DIR/.env" ] && cp -a "$APP_DIR/.env" "$ROLLBACK_DIR/env"

    step "نقطه‌ی بازگشت: ${ROLLBACK_REF:0:8}"
}

rollback() {
    local code=$?

    trap - ERR EXIT
    [ "$code" -eq 0 ] && return 0
    [ -n "$ROLLBACK_REF" ] || return 0

    printf '\n\033[1;31m✗ به‌روزرسانی شکست خورد — برگرداندن سایت به حالت قبل…\033[0m\n' >&2

    if [ -d "$ROLLBACK_DIR/code" ]; then
        rsync -a --delete "${RSYNC_KEEP[@]}" "$ROLLBACK_DIR/code/" "$APP_DIR/" >/dev/null 2>&1 || true
    else
        git -C "$APP_DIR" reset --hard "$ROLLBACK_REF" >/dev/null 2>&1 || true
    fi

    if [ -d "$ROLLBACK_DIR/build" ]; then
        rm -rf "$APP_DIR/public/build"
        cp -a "$ROLLBACK_DIR/build" "$APP_DIR/public/build"
    fi

    if [ -d "$ROLLBACK_DIR/cache" ]; then
        rm -rf "$APP_DIR/bootstrap/cache"
        cp -a "$ROLLBACK_DIR/cache" "$APP_DIR/bootstrap/cache"
    fi

    [ -f "$ROLLBACK_DIR/env" ] && cp -a "$ROLLBACK_DIR/env" "$APP_DIR/.env"

    # ساختِ نیمه‌کاره نباید در public بماند؛ nginx سرو می‌کندش
    rm -rf "$APP_DIR/public/build-next"

    chown -R www-data:www-data "$APP_DIR" 2>/dev/null || true
    systemctl reload "php$PHP_VERSION-fpm" 2>/dev/null || true

    printf '\033[1;33m  سایت به کامیت %s برگشت و باید بالا باشد.\033[0m\n' "${ROLLBACK_REF:0:8}" >&2
    printf '  خطای بالا را بفرستید؛ دیتابیس دست نخورده است و .env هم به حالت قبل برگشت.\n\n' >&2

    exit "$code"
}

trap rollback ERR EXIT

snapshot

# ------------------------------------------------------------------ سورس ----
step "دریافت سورس در $APP_DIR"

# بعد از chown به www-data، اجرای مجدد اسکریپت با root به گارد
# «dubious ownership» گیت می‌خورد؛ این خط اجازه‌ی به‌روزرسانی را می‌دهد.
git config --global --add safe.directory "$APP_DIR" 2>/dev/null || true

# ---------------------------------------------------------------- برنچ ----
#
# اگر کاربر BRANCH نداده و نصبِ قبلی هست، همان برنچی که روی سرور است می‌ماند.
#
# پیش‌تر اینجا یک عددِ ثابت بود و به‌روزرسانیِ بدونِ BRANCH سرور را با
# reset --hard به آن برنچ می‌برد — یعنی سروری که روی برنچ تازه بود، بی‌صدا
# صدوشصت کامیت عقب می‌رفت. دستورِ به‌روزرسانیِ خودِ README هم همین تله را
# داشت.
if [ -z "$BRANCH" ] && [ -d "$APP_DIR/.git" ]; then
    BRANCH="$(git -C "$APP_DIR" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"

    # HEAD جداافتاده نامِ برنچ ندارد و رشته‌ی «HEAD» برمی‌گرداند
    [ "$BRANCH" = "HEAD" ] && BRANCH=""

    [ -n "$BRANCH" ] && step "برنچِ روی سرور: $BRANCH"
fi

BRANCH="${BRANCH:-$DEFAULT_BRANCH}"

if [ -n "$BUNDLE" ]; then
    #
    # کد از بسته، با --delete: پرونده‌ای که در نسخه‌ی تازه حذف شده، اینجا هم
    # می‌رود. بی آن، مهاجرت یا مسیرِ حذف‌شده‌ای جا می‌ماند و دوباره اجرا می‌شد.
    #
    mkdir -p "$APP_DIR"
    rsync -a --delete "${RSYNC_KEEP[@]}" "$BUNDLE_DIR/" "$APP_DIR/"
    mkdir -p "$APP_DIR"/storage/{app/public,framework/{cache/data,sessions,views},logs} "$APP_DIR/bootstrap/cache"
elif [ -d "$APP_DIR/.git" ]; then
    # refspec صریح لازم است: کلون با --branch تک‌برنچی است و فقط برنچِ همان
    # کلون را در refs/remotes نگه می‌دارد. با fetch ساده، origin/$BRANCH برای
    # هر برنچ دیگری اصلاً ساخته نمی‌شود و reset با «unknown revision» می‌ایستد.
    git -C "$APP_DIR" fetch --depth 1 origin "+refs/heads/$BRANCH:refs/remotes/origin/$BRANCH"
    git -C "$APP_DIR" reset --hard "refs/remotes/origin/$BRANCH"

    # نام برنچ محلی هم با برنچ مقصد یکی می‌شود؛ وگرنه پس از تعویض BRANCH،
    # git status نام برنچ قبلی را نشان می‌دهد و گمراه‌کننده است.
    git -C "$APP_DIR" checkout -B "$BRANCH"

    # شناسنامه‌ی بسته‌ی قبلی، اگر بوده، دیگر درست نیست
    rm -f "$APP_DIR/RELEASE"
else
    mkdir -p "$(dirname "$APP_DIR")"
    git clone --depth 1 --branch "$BRANCH" "$REPO" "$APP_DIR"
fi

cd "$APP_DIR"

# ---------------------------------------------------------------- وابستگی ---
step "نصب وابستگی‌ها و ساخت assets"

if [ -n "$BUNDLE" ]; then
    # vendor و assetها در بسته‌اند. فقط فهرستِ بسته‌های لاراول، که در ساختِ
    # بسته (بی ‎.env) ساخته نمی‌شود.
    php artisan package:discover --ansi
else

export COMPOSER_ALLOW_SUPERUSER=1
composer install --no-dev --optimize-autoloader --no-interaction --prefer-dist
npm ci --no-audit --no-fund

#
# حافظه‌ی مبادله، اگر رم کم است و swap ندارد.
#
# ساختِ assets سنگین‌ترین مرحله‌ی این اسکریپت است و روی سرورِ دو گیگابایتیِ
# بی‌swap، کرنل فرایندِ node را می‌کُشد. پیامش هم گویا نیست: «Killed» و
# کدِ ۱۳۷. نتیجه‌اش public/build نیمه‌کاره است، یعنی مانیفستِ ناقص و ۵۰۰
# روی هر صفحه — همان خرابی‌ای که پس از به‌روزرسانی دیده می‌شد.
#
# یک‌بار ساخته می‌شود و می‌ماند؛ اجرای دوباره دست نمی‌زند.
TOTAL_RAM_MB="$(free -m | awk '/^Mem:/{print $2}')"
SWAP_MB="$(free -m | awk '/^Swap:/{print $2}')"

if [ "${TOTAL_RAM_MB:-0}" -lt 3000 ] && [ "${SWAP_MB:-0}" -lt 512 ] && [ ! -f /swapfile ]; then
    step "ساختن ۲ گیگابایت swap (رم ${TOTAL_RAM_MB}MB، بی‌swap)"

    if fallocate -l 2G /swapfile 2>/dev/null || dd if=/dev/zero of=/swapfile bs=1M count=2048 status=none; then
        chmod 600 /swapfile
        mkswap /swapfile >/dev/null
        swapon /swapfile
        grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
    else
        printf '  \033[1;33mswap ساخته نشد؛ ساختِ assets ممکن است با کمبود حافظه بمیرد.\033[0m\n'
    fi
fi

#
# ساخت در جای دیگر، و جابه‌جایی در پایان.
#
# vite پیش از ساختن، پوشه‌ی مقصد را خالی می‌کند. اگر مستقیم روی
# public/build می‌ساخت و وسطِ کار می‌مُرد، assetهای سالمِ قبلی هم رفته
# بودند و سایت تا پایانِ عیب‌یابی پایین می‌ماند. این‌طور، تا لحظه‌ی آخر
# نسخه‌ی قبلی سرِ جایش است.
BUILD_TMP="$APP_DIR/public/build-next"
rm -rf "$BUILD_TMP"

npm run build -- --outDir "$BUILD_TMP" --emptyOutDir

[ -f "$BUILD_TMP/manifest.json" ] || [ -f "$BUILD_TMP/.vite/manifest.json" ] \
    || die "ساختِ assets مانیفست نداد — جابه‌جایی انجام نشد و سایت دست‌نخورده ماند."

rm -rf "$APP_DIR/public/build"
mv "$BUILD_TMP" "$APP_DIR/public/build"

fi # BUNDLE

# -------------------------------------------------------------------- env ---
step "پیکربندی محیط"

[ -f .env ] || cp .env.example .env
grep -q '^APP_KEY=base64' .env || php artisan key:generate --force

if [ -n "$DOMAIN" ]; then
    #
    # با SSL=1 هم فعلاً http می‌نشیند؛ https بعد از موفقیتِ certbot.
    #
    # ترتیب مهم است. تا گرفتنِ گواهی صد خط مانده، و اگر certbot شکست بخورد
    # — DNS هنوز نرسیده، چالش به سرور نمی‌رسد، سقفِ درخواست پر است — ‎.env
    # با https می‌ماند و هیچ‌چیز روی ۴۴۳ نیست. آن‌وقت لاراول هر بازدید را
    # به https می‌فرستد و سایت از بیرون بسته می‌شود، در حالی که از داخل
    # سالم است و هیچ لاگی هم ندارد. همان «بعد از هر به‌روزرسانی بالا
    # نمی‌آید».
    APP_URL="http://$DOMAIN"
else
    #
    # بی DOMAIN، نشانیِ موجود دست نمی‌خورد.
    #
    # پیش‌تر اینجا بی‌قید و شرط IP سرور می‌نشست، یعنی اولین به‌روزرسانیِ
    # بدونِ DOMAIN، دامنه‌ای را که مدیر دستی در .env گذاشته بود پاک می‌کرد.
    # اثرش بی‌صداست: سایت بالا می‌آید ولی canonical و sitemap و لینک‌های
    # مطلق به IP اشاره می‌کنند.
    #
    # فقط نصبِ تازه — یا .env ای که هنوز روی مقدارِ نمونه مانده — IP می‌گیرد.
    APP_URL="$(sed -n 's/^APP_URL=//p' .env | head -1 | tr -d '\r"')"

    case "$APP_URL" in
        ''|http://localhost*|https://localhost*)
            APP_URL="http://$(hostname -I | awk '{print $1}')" ;;
    esac
fi

sed -i "s|^APP_ENV=.*|APP_ENV=production|" .env
sed -i "s|^APP_DEBUG=.*|APP_DEBUG=false|" .env

# نشست‌ها رمزنگاری‌شده. ‎.env ِ سرورهای قدیم «false» ِ صریح داشت که بر پیش‌فرضِ
# پیکربندی می‌چربید. یک‌بار همه از پنل بیرون می‌روند و دوباره وارد می‌شوند.
if grep -q '^SESSION_ENCRYPT=' .env; then
    sed -i "s|^SESSION_ENCRYPT=.*|SESSION_ENCRYPT=true|" .env
else
    echo "SESSION_ENCRYPT=true" >> .env
fi
sed -i "s|^APP_URL=.*|APP_URL=$APP_URL|" .env

#
# بی DOMAIN، دامنه را از APP_URL درمی‌آوریم.
#
# چون اجرای بعدی — یک به‌روزرسانیِ ساده‌ی کد — بلوکِ nginx را از نو
# می‌نویسد. اگر ندانیم دامنه چیست، server_name می‌شود catch-all و گواهیِ
# گرفته‌شده هم با همان بازنویسی پاک می‌شود: سایت بی‌صدا از https می‌افتد.
# مدیر یک‌بار دامنه را گفته و در .env هست؛ همان کافی است.
if [ -z "$DOMAIN" ]; then
    CAND="${APP_URL#http://}"
    CAND="${CAND#https://}"
    CAND="${CAND%%/*}"
    CAND="${CAND%%:*}"
    CAND="${CAND#www.}"   # وگرنه server_name می‌شود «www.x www.www.x»

    case "$CAND" in
        *[!0-9.]*)                       # IP خالی نیست
            case "$CAND" in
                localhost) ;;
                *.*) DOMAIN="$CAND" ;;   # و شکلِ دامنه دارد
            esac ;;
    esac
fi

if [ "$DB" = "mysql" ]; then
    if [ -z "$DB_PASSWORD" ]; then
        DB_PASSWORD="$(openssl rand -base64 24 | tr -d '/+=' | head -c 24)"
        printf '\nرمز دیتابیس ساخته‌شده: %s\n' "$DB_PASSWORD"
    fi

    mysql -e "CREATE DATABASE IF NOT EXISTS \`$DB_NAME\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
    mysql -e "CREATE USER IF NOT EXISTS '$DB_USER'@'localhost' IDENTIFIED BY '$DB_PASSWORD';"
    mysql -e "ALTER USER '$DB_USER'@'localhost' IDENTIFIED BY '$DB_PASSWORD';"
    mysql -e "GRANT ALL PRIVILEGES ON \`$DB_NAME\`.* TO '$DB_USER'@'localhost'; FLUSH PRIVILEGES;"

    sed -i "s|^DB_CONNECTION=.*|DB_CONNECTION=mysql|" .env
    sed -i "s|^# *DB_HOST=.*|DB_HOST=127.0.0.1|;    s|^DB_HOST=.*|DB_HOST=127.0.0.1|" .env
    sed -i "s|^# *DB_PORT=.*|DB_PORT=3306|;         s|^DB_PORT=.*|DB_PORT=3306|" .env
    sed -i "s|^# *DB_DATABASE=.*|DB_DATABASE=$DB_NAME|; s|^DB_DATABASE=.*|DB_DATABASE=$DB_NAME|" .env
    sed -i "s|^# *DB_USERNAME=.*|DB_USERNAME=$DB_USER|; s|^DB_USERNAME=.*|DB_USERNAME=$DB_USER|" .env
    sed -i "s|^# *DB_PASSWORD=.*|DB_PASSWORD=$DB_PASSWORD|; s|^DB_PASSWORD=.*|DB_PASSWORD=$DB_PASSWORD|" .env
else
    sed -i "s|^DB_CONNECTION=.*|DB_CONNECTION=sqlite|" .env
    touch database/database.sqlite
fi

# --------------------------------------------------------------- دیتابیس ----
step "مهاجرت دیتابیس"

if php artisan migrate:status >/dev/null 2>&1; then
    php artisan migrate --force            # نصب قبلی: فقط مهاجرت‌های جدید
else
    php artisan migrate --seed --force     # نصب تازه: با داده‌ی نمونه
fi

#
# فروشگاهِ روشن ولی بی عرضه، یک ویترینِ خالی است.
#
# نصبِ موجود فقط migrate می‌گیرد، پس روزی که مدیر کلید را روشن می‌کند هیچ
# فروشنده و عرضه‌ای وجود ندارد: پیوندِ «فروشگاه» در منو می‌آید و صفحه‌اش
# سفید است. خودِ کاشت از بارِ دوم به بعد کاری نمی‌کند — شرطش آنجاست — پس
# اینجا بی‌قید صدایش می‌زنیم.
case "$(sed -n 's/^SHOP_ENABLED=//p' .env | head -1 | tr -d '\r" ')" in
    1|true|TRUE|True|on)
        step "داده‌ی اولیه‌ی فروشگاه"
        php artisan db:seed --class=ShopSeeder --force ;;
esac

# پیوند storage برای تصویرهای آپلودشده حیاتی است: بدون آن هر عکس ۴۰۳ می‌گیرد
# و سایت بی‌صدا بدون تصویر می‌ماند. پس شکستش را رد نمی‌کنیم.
# پیوندِ موجود را دوباره نمی‌سازیم: storage:link رویش «ERROR» چاپ می‌کرد و نصبِ سالم خراب به نظر می‌رسید
[ -e public/storage ] || php artisan storage:link || true

if [ ! -e public/storage ]; then
    printf '\n\033[1;31m✗ پیوند public/storage ساخته نشد — تصویرهای آپلودشده نمایش داده نمی‌شوند.\033[0m\n'
    printf '  دستی اجرا کنید: cd %s && sudo -u www-data php artisan storage:link\n\n' "$APP_DIR"
fi

# ------------------------------------------------------------ عکس‌ها ----
#
# نسخه‌های سبکِ WebP برای عکس‌های آپلودشده. هر اجرا فقط کم‌وکسری را می‌سازد،
# پس اجرای اول چند ثانیه و بعدی‌ها تقریباً هیچ. شکستش سایت را نمی‌شکند:
# بی نسخه، همان عکسِ اصل فرستاده می‌شود.
step "بهینه‌سازی عکس‌ها"
php artisan media:optimize || printf '  \033[1;33mبهینه‌سازی عکس‌ها کامل نشد؛ عکس‌های اصل نمایش داده می‌شوند.\033[0m\n'

# ------------------------------------------------------- پشتیبانِ روزانه ----
#
# هر شب دیتابیس و رسیدهای واریز — آنچه از دست رفتنش جبران‌ناپذیر است — در
# ‎/root/kian-backups، با نگهداریِ چهارده روز. عکس‌های سایت (حجیم و قابلِ
# بازسازی از پنل) با دستورِ پشتیبانِ کاملِ README گرفته می‌شوند.
#
# VACUUM INTO و نه cp: کپیِ خامِ دیتابیسی که همان لحظه نوشته می‌شود، نیمه‌کاره
# درمی‌آید و بی‌صدا خراب است.
if [ "$DB" = "sqlite" ]; then
    step "پشتیبانِ خودکارِ روزانه"
    mkdir -p /etc/cron.daily
    cat > /etc/cron.daily/kian-backup << CRON
#!/bin/sh
set -e
APP="$APP_DIR"
DIR=/root/kian-backups
STAMP=\$(date +%Y%m%d)
mkdir -p "\$DIR" && chmod 700 "\$DIR"
rm -f "\$DIR/db-\$STAMP.sqlite" "\$DIR/db-\$STAMP.sqlite.gz"
php -r '(new PDO("sqlite:".\$argv[1]))->exec("VACUUM INTO ".(new PDO("sqlite::memory:"))->quote(\$argv[2]));' "\$APP/database/database.sqlite" "\$DIR/db-\$STAMP.sqlite"
gzip -f "\$DIR/db-\$STAMP.sqlite"
[ -d "\$APP/storage/app/private" ] && tar -czf "\$DIR/private-\$STAMP.tar.gz" -C "\$APP/storage/app" private
find "\$DIR" -type f -name '*.gz' -mtime +14 -delete
CRON
    chmod 755 /etc/cron.daily/kian-backup
    printf '  هر شب در ‎/root/kian-backups — دیتابیس و رسیدها، ۱۴ روز\n'
fi

# --------------------------------------------------------------- fail2ban ----
#
# بستنِ IP در دیواره‌ی آتش، دو جا:
#   sshd       — حدسِ گذرواژه‌ی SSH؛ روی هر سروری با IP ِ عمومی هر روز هست.
#   kian-admin — ورودِ ناموفق به پنل. لاراول خودش «ایمیل + IP» را محدود می‌کند،
#                ولی رباتی که هر بار ایمیلِ دیگری می‌زند از آن رد می‌شود؛ اینجا
#                خودِ IP بسته می‌شود. منبع: storage/logs/security.log.
#
# شکستش سایت را برنمی‌گرداند — fail2ban لایه‌ی اضافه است، نه شرطِ بالا بودن.
step "fail2ban"

# نصبِ fail2ban سقفِ زمانی دارد: لایه‌ی اضافه است و نباید کلِ به‌روزرسانی را
# نگه دارد. دریافت جدا از نصب است تا فقط همان (که به شبکه وابسته است) با
# timeout قطع شود — قطع‌کردنِ dpkg وسطِ نصب بسته را نیمه‌کاره می‌گذاشت.
# ورودی از ‎/dev/null است: اسکریپت از curl | bash می‌آید و stdin خودِ اسکریپت است.
fail2ban_install() {
    [ "${SKIP_FAIL2BAN:-0}" = "1" ] && return 1
    command -v fail2ban-client >/dev/null && return 0
    printf '  نصبِ fail2ban (حداکثر ۵ دقیقه)…\n'
    timeout 300 apt-get install -y -qq --download-only fail2ban </dev/null >/dev/null 2>&1 || return 1
    apt-get install -y -qq fail2ban </dev/null >/dev/null 2>&1
}

if [ "${SKIP_FAIL2BAN:-0}" = "1" ]; then
    printf '  SKIP_FAIL2BAN=1 — رد شد.\n'
elif fail2ban_install; then
    touch "$APP_DIR/storage/logs/security.log"
    chown www-data:www-data "$APP_DIR/storage/logs/security.log"

    mkdir -p /etc/fail2ban/filter.d /etc/fail2ban/jail.d
    cat > /etc/fail2ban/filter.d/kian-admin.conf << 'F2B'
[Definition]
failregex = admin-login-(?:failed|throttled) ip=<HOST>(?:\s|$)
ignoreregex =
F2B

    cat > /etc/fail2ban/jail.d/kian.conf << F2B
[sshd]
enabled  = true
maxretry = 6
findtime = 10m
bantime  = 1h

[kian-admin]
enabled  = true
port     = http,https
filter   = kian-admin
logpath  = $APP_DIR/storage/logs/security.log
backend  = polling
maxretry = 10
findtime = 10m
bantime  = 1h
F2B

    if timeout 30 fail2ban-client -t </dev/null >/dev/null 2>&1; then
        timeout 60 systemctl enable --now fail2ban </dev/null >/dev/null 2>&1 || timeout 60 service fail2ban start </dev/null >/dev/null 2>&1 || true
        timeout 60 systemctl restart fail2ban </dev/null >/dev/null 2>&1 || timeout 60 service fail2ban restart </dev/null >/dev/null 2>&1 || true
        printf '  SSH: ۶ تلاشِ ناموفق در ۱۰ دقیقه، پنل: ۱۰ — هر دو یک ساعت بسته\n'
    else
        rm -f /etc/fail2ban/jail.d/kian.conf
        printf '  \033[1;33m! پیکربندیِ fail2ban پذیرفته نشد؛ کنار گذاشته شد.\033[0m\n'
    fi
else
    printf '  \033[1;33m! fail2ban نصب نشد (یا دیر کرد)؛ سایت بی آن هم کار می‌کند.\033[0m\n'
fi

# ------------------------------------------------------------- دسترسی‌ها ----
step "تنظیم دسترسی‌ها و کش"

php artisan optimize
chown -R www-data:www-data "$APP_DIR"
# ‎.env رمزها را دارد: فقط www-data (و root) — نه هر کاربرِ دیگرِ سرور
chmod 640 "$APP_DIR/.env"
find "$APP_DIR/storage" "$APP_DIR/bootstrap/cache" -type d -exec chmod 775 {} +
find "$APP_DIR/storage" "$APP_DIR/bootstrap/cache" -type f -exec chmod 664 {} +
[ -f database/database.sqlite ] && chmod 664 database/database.sqlite

# ------------------------------------------------------------------ nginx ---
step "پیکربندی nginx"

# روی سرورهایی که IPv6 غیرفعال است، listen [::] باعث شکست nginx -t می‌شود
IPV6_LISTEN=""
[ -f /proc/net/if_inet6 ] && IPV6_LISTEN="listen [::]:80;"

# بی دامنه، بلوک باید catch-all باشد؛ با دامنه، هم apex و هم www را بگیرد —
# وگرنه www به بلوکِ پیش‌فرضِ nginx می‌افتد و نه به سایت.
if [ -n "$DOMAIN" ]; then
    SERVER_NAME="$DOMAIN www.$DOMAIN"
else
    SERVER_NAME="_"
fi

#
# سرآیندهای امنیتیِ فایل‌های ایستا.
#
# صفحه‌های پویا سرآیندشان را از لاراول می‌گیرند (App\Http\Middleware\SecurityHeaders).
# اینجا فقط آنچه nginx مستقیم می‌دهد. یک snippet ِ جدا لازم است چون add_header
# ِ nginx ارث نمی‌رسد: هر location ای که خودش add_header دارد (کشِ assetها)
# سرآیندهای سطحِ server را گم می‌کرد. و در سطحِ server هم نمی‌ماند، چون روی
# پاسخ‌های لاراول تکراری می‌شد — X-Frame-Options ِ دوگانه (SAMEORIGIN و DENY ِ
# پنل) را مرورگر ناسازگار می‌خواند و نادیده می‌گیرد.
mkdir -p /etc/nginx/snippets
cat > /etc/nginx/snippets/kian-static-headers.conf << 'SNIP'
add_header X-Content-Type-Options "nosniff" always;
add_header X-Frame-Options "SAMEORIGIN" always;
add_header Referrer-Policy "strict-origin-when-cross-origin" always;
SNIP

cat > /etc/nginx/sites-available/kian << NGINX
server {
    listen 80;
    $IPV6_LISTEN
    server_name $SERVER_NAME;
    root $APP_DIR/public;

    index index.php;
    charset utf-8;
    client_max_body_size 32M;
    server_tokens off;

    location / {
        include snippets/kian-static-headers.conf;
        try_files \$uri \$uri/ /index.php?\$query_string;
    }

    location ~ ^/index\.php(/|\$) {
        fastcgi_pass unix:/run/php/php$PHP_VERSION-fpm.sock;
        fastcgi_split_path_info ^(.+\.php)(/.*)\$;
        include fastcgi_params;
        fastcgi_param SCRIPT_FILENAME \$realpath_root\$fastcgi_script_name;
        fastcgi_param DOCUMENT_ROOT \$realpath_root;
        internal;
    }

    #
    # محتوای فعال در آپلودها هرگز اجرا نمی‌شود.
    #
    # پنل دیگر SVG و HTML نمی‌پذیرد؛ این برای فایلی است که پیش‌تر آمده یا از
    # راهِ دیگری برسد. CSP ِ sandbox اسکریپت را حتی اگر مرورگر سند را باز کند
    # می‌بندد، و attachment آن را دانلود می‌کند نه نمایش. PHP هم که هرگز به
    # fpm نمی‌رسد (فقط index.php می‌رسد) — اینجا متنش هم سرو نمی‌شود.
    location ~* ^/storage/.*\.(php\d?|phtml|phar)\$ { deny all; }
    location ~* ^/storage/.*\.(svgz?|html?|xhtml|xml|js|mjs)\$ {
        include snippets/kian-static-headers.conf;
        add_header Content-Security-Policy "default-src 'none'; style-src 'unsafe-inline'; sandbox" always;
        add_header Content-Disposition "attachment" always;
    }

    # فونت‌ها و assets ساخته‌شده‌ی Vite هش دارند، پس تا یک سال کش می‌شوند
    location ~* ^/build/.*\.(css|js|woff2?)\$ {
        expires 1y;
        access_log off;
        include snippets/kian-static-headers.conf;
        add_header Cache-Control "public, immutable";
    }

    # عکس‌های آپلودشده نامِ تصادفی دارند و هرگز بازنویسی نمی‌شوند — عکسِ تازه
    # نامِ تازه می‌گیرد. پس مثل assetهای Vite می‌توانند یک سال کش شوند.
    location ~* ^/storage/.*\.(png|jpe?g|webp|avif|gif)\$ {
        expires 1y;
        access_log off;
        include snippets/kian-static-headers.conf;
        add_header Cache-Control "public, immutable";
    }

    location ~* \.(svg|png|jpg|jpeg|webp|avif|ico|mp4)\$ {
        expires 30d;
        access_log off;
        include snippets/kian-static-headers.conf;
    }

    location ~ /\.(?!well-known).* { deny all; }

    gzip on;
    gzip_vary on;
    gzip_types text/css text/plain application/javascript application/json image/svg+xml application/xml;
    gzip_min_length 512;

    error_page 404 /index.php;
    access_log /var/log/nginx/kian-access.log;
    error_log  /var/log/nginx/kian-error.log;
}
NGINX

ln -sf /etc/nginx/sites-available/kian /etc/nginx/sites-enabled/kian
rm -f /etc/nginx/sites-enabled/default
nginx -t

if [ -d /run/systemd/system ]; then
    systemctl enable --now "php$PHP_VERSION-fpm" nginx
    systemctl reload nginx
else
    # کانتینر یا WSL بدون systemd
    service "php$PHP_VERSION-fpm" restart || true
    service nginx restart || true
fi

# -------------------------------------------------------------------- ssl ---
#
# گواهیِ گرفته‌شده در هر اجرا دوباره سر جایش می‌نشیند.
#
# بلوکِ nginx بالاتر از نو نوشته شد و هر چه certbot اضافه کرده بود — بلوکِ
# ۴۴۳ و ریدایرکتِ http→https — با همان بازنویسی رفت. بی این، یک
# به‌روزرسانیِ ساده‌ی کد (بدون SSL=1) سایت را بی‌صدا از https می‌انداخت و
# چون APP_URL همچنان https بود، از بیرون بسته می‌شد.
SSL_AUTO=0

if [ "$SSL" != "1" ] && [ -n "$DOMAIN" ] && [ -f "/etc/letsencrypt/live/$DOMAIN/fullchain.pem" ]; then
    SSL=1
    SSL_AUTO=1
fi

if [ "$SSL" = "1" ] && [ -n "$DOMAIN" ]; then
    [ "$SSL_AUTO" = "1" ] \
        && step "گواهیِ موجودِ $DOMAIN دوباره نصب می‌شود" \
        || step "گرفتن گواهی SSL برای $DOMAIN"
    # certbot یک بار نصب می‌شود؛ هر به‌روزرسانی دوباره سراغِ apt نمی‌رود
    if ! command -v certbot >/dev/null || ! dpkg -s python3-certbot-nginx >/dev/null 2>&1; then
        if ! apt-get install -y -qq certbot python3-certbot-nginx >/dev/null; then
            # روی مسیرِ خودکار، نبودنِ certbot نباید کدِ سالم را برگرداند
            [ "$SSL_AUTO" = "1" ] || die "certbot نصب نشد."
            printf '\n\033[1;33m  ! certbot نصب نشد؛ گواهیِ موجود دوباره نصب نمی‌شود.\033[0m\n'
        fi
    fi

    #
    # www هم در گواهی می‌آید، اگر رکوردش به همین سرور اشاره کند.
    #
    # شرطی است و نه همیشگی: certbot برای هر دامنه‌ای که در خط فرمان بیاید
    # چالش می‌گیرد، و اگر www جایی اشاره نکند کلِ درخواست شکست می‌خورد —
    # یعنی apex هم بی‌گواهی می‌ماند. پس اول می‌پرسیم DNS چه می‌گوید.
    CERT_DOMAINS="-d $DOMAIN"

    if [ "${WWW:-auto}" != "0" ] && getent hosts "www.$DOMAIN" >/dev/null 2>&1; then
        CERT_DOMAINS="$CERT_DOMAINS -d www.$DOMAIN"
        step "www.$DOMAIN هم در گواهی می‌آید"
    fi

    #
    # روی مسیرِ خودکار، شکستِ certbot نباید استقرار را برگرداند.
    #
    # آنجا هدف فقط بازنشاندنِ گواهیِ موجود است؛ اگر نشد، سایت روی http
    # می‌ماند و بالا هست — که بهتر از برگرداندنِ یک به‌روزرسانیِ درستِ کد
    # است. ولی وقتی مدیر خودش SSL=1 زده، شکست یعنی شکست.
    CERT_OK=1

    if [ "$SSL_AUTO" = "1" ]; then
        # shellcheck disable=SC2086
        certbot --nginx $CERT_DOMAINS --non-interactive --agree-tos \
            --register-unsafely-without-email --redirect || CERT_OK=0

        [ "$CERT_OK" = "1" ] || printf '\n\033[1;33m  ! نصبِ دوباره‌ی گواهی نشد؛ سایت روی http بالا می‌ماند.\033[0m\n'
    else
        # shellcheck disable=SC2086
        certbot --nginx $CERT_DOMAINS --non-interactive --agree-tos \
            --register-unsafely-without-email --redirect
    fi

    #
    # HTTP/2 روی ۴۴۳.
    #
    # certbot فقط «listen 443 ssl» می‌نویسد، یعنی HTTP/1.1. آنجا مرورگرِ گوشی
    # برای CSS و قلم‌ها و عکس‌ها چند اتصالِ جدا باز می‌کند و هر کدام دست‌دادنِ
    # TLS ِ خودش را دارد — روی اینترنتِ همراه با تأخیرِ بالا، همین FCP و LCP ِ
    # کاربرانِ واقعی را به ۳ ثانیه می‌رساند. HTTP/2 همه را روی یک اتصال می‌برد.
    #
    # nginx ِ اوبونتو ۲۴ نسخه‌ی ۱٫۲۴ است و http2 را روی listen می‌خواهد؛ از
    # ۱٫۲۵٫۱ دستورِ جدای «http2 on». اگر nginx -t نپذیرفت، پیکربندی برمی‌گردد.
    if [ "$CERT_OK" = "1" ] && [ -f /etc/nginx/sites-available/kian ]; then
        NGX=/etc/nginx/sites-available/kian
        cp -a "$NGX" "$NGX.pre-http2"
        NGINX_VER="$(nginx -v 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"

        if [ "$(printf '%s\n1.25.1\n' "$NGINX_VER" | sort -V | head -1)" = "1.25.1" ]; then
            grep -q 'http2 on;' "$NGX" || sed -i '0,/listen 443 ssl;/s//listen 443 ssl;\n    http2 on;/' "$NGX"
        else
            sed -i -E 's/listen (\[::\]:)?443 ssl( ipv6only=on)?;/listen \1443 ssl http2\2;/' "$NGX"
        fi

        if nginx -t >/dev/null 2>&1; then
            systemctl reload nginx 2>/dev/null || service nginx reload
            grep -q 'http2' "$NGX" && step "HTTP/2 روشن است"
        else
            cp -a "$NGX.pre-http2" "$NGX"
            printf '\n\033[1;33m  ! nginx پیکربندیِ HTTP/2 را نپذیرفت؛ همان HTTP/1.1 ماند.\033[0m\n'
        fi
        rm -f "$NGX.pre-http2"
    fi

    # حالا که گواهی سر جایش است و ۴۴۳ شنونده دارد، نشانی هم https می‌شود
    if [ "$CERT_OK" = "1" ]; then
        APP_URL="https://$DOMAIN"
        sed -i "s|^APP_URL=.*|APP_URL=$APP_URL|" .env
        php artisan config:cache >/dev/null
        chown www-data:www-data "$APP_DIR/.env"
        chown -R www-data:www-data "$APP_DIR/bootstrap/cache"
    fi
fi

# ------------------------------------------------------------- سلامت ----
#
# آخرین حرف را خودِ سایت می‌زند و نه موفق‌بودنِ دستورها.
#
# تا حالا اسکریپت «نصب کامل شد» می‌گفت چون هیچ فرمانی خطا نداده بود، در
# حالی که صفحه می‌توانست ۵۰۰ بدهد — مانیفستِ ناقص، کشِ کهنه، سرویسی که
# بالا نیامده. تنها سنجشِ معتبر، خواستنِ خودِ صفحه است.
#
# شکستش به تله‌ی بالا می‌خورد و همه‌چیز به حالت قبل برمی‌گردد.
step "بررسی سلامت سایت"

systemctl reload "php$PHP_VERSION-fpm" >/dev/null 2>&1 || true
systemctl reload nginx >/dev/null 2>&1 || true

HEALTH_HOST="${DOMAIN:-localhost}"
HEALTH_CODE=""
HEALTH_REDIRECT=""

# یک درخواست به همین سرور. «کد|نشانیِ بعدی» برمی‌گرداند.
#
# ‏--resolve دامنه را به ۱۲۷.۰.۰.۱ می‌بندد تا سنجش به DNS و شبکه‌ی بیرون
# گره نخورد، و ‎-k چون اینجا سلامتِ اپ سنجیده می‌شود و نه اعتبارِ گواهی.
hit() {
    curl -s -o /dev/null -w '%{http_code}|%{redirect_url}' --max-time 15 -k \
        --resolve "$HEALTH_HOST:80:127.0.0.1" \
        --resolve "$HEALTH_HOST:443:127.0.0.1" \
        -H "Host: $HEALTH_HOST" "$1" 2>/dev/null || true
}

#
# اگر ۴۴۳ شنونده دارد، ریدایرکت را همان‌طور که هست دنبال می‌کنیم.
#
# وگرنه در هر پرش https را به http برمی‌گردانیم: TLS ممکن است جای دیگری
# تمام شود — کلودفلر، یک لودبالانسر — و آن لایه هم دقیقاً همین کار را با
# درخواست می‌کند. پس نبودِ شنونده روی ۴۴۳ به‌تنهایی خرابی نیست.
HAS_443=0
ss -ltn 2>/dev/null | grep -q ':443' && HAS_443=1

#
# دنبالِ ریدایرکت می‌رویم و فقط به کدِ آخر اعتماد می‌کنیم.
#
# نتیجه در HEALTH_CODE، و نخستین ریدایرکت در HEALTH_REDIRECT.
walk() {
    local url="$1" out next hop=0

    HEALTH_CODE=""
    HEALTH_REDIRECT=""

    while [ "$hop" -lt 5 ]; do
        out="$(hit "$url")"
        HEALTH_CODE="${out%%|*}"
        next="${out#*|}"

        case "$HEALTH_CODE" in
            3*) [ -n "$next" ] || break
                [ "$hop" -eq 0 ] && HEALTH_REDIRECT="$next"

                #
                # پایین‌آوردنِ اسکیم فقط وقتی ۴۴۳ خالی است.
                #
                # وگرنه ریدایرکتِ http→https خودِ nginx را خنثی می‌کند و
                # همان نشانی دوباره درخواست می‌شود: حلقه‌ای که آخرش ۳۰۱
                # می‌ماند و یک استقرارِ درست را برمی‌گرداند. همین یک‌بار
                # پیش آمد، درست بعد از آنکه certbot گواهی را گرفته بود.
                [ "$HAS_443" = "1" ] && url="$next" || url="http://${next#http*://}"

                hop=$((hop + 1)) ;;
            *) break ;;
        esac
    done
}

for _ in 1 2 3 4 5 6 7 8 9 10; do
    walk "http://$HEALTH_HOST/"

    case "$HEALTH_CODE" in
        2*) break ;;
    esac

    sleep 2
done

#
# فقط ۲xx سالم است.
#
# تا دیروز ۳xx هم «✓» می‌گرفت و دنبالش نمی‌رفت — و سروری که ریشه‌اش به
# بن‌بست ریدایرکت می‌شد، «نصب کامل شد» می‌گرفت.
case "$HEALTH_CODE" in
    2*)
        printf '  صفحه‌ی اصلی: HTTP %s ✓\n' "$HEALTH_CODE"
        ;;
    *)
        printf '\n  آخرین خطای لاراول:\n' >&2
        tail -n 20 "$APP_DIR/storage/logs/laravel.log" 2>/dev/null | sed 's/^/    /' >&2
        die "سایت پس از به‌روزرسانی بالا نیامد (HTTP ${HEALTH_CODE:-بی‌پاسخ})."
        ;;
esac

#
# اپ سالم است، ولی آیا بازدیدکننده هم به آن می‌رسد؟
#
# اگر ریشه به https می‌رود و اینجا چیزی روی ۴۴۳ نیست، یا جلوترش لایه‌ای
# هست که TLS را تمام می‌کند — که درست است — یا نیست و سایت از بیرون بسته
# است. از روی سرور نمی‌شود بینشان فرق گذاشت، پس برنمی‌گردانیم و فقط
# می‌گوییم؛ بازگرداندن هم دردی از این دوا نمی‌کند.
case "$HEALTH_REDIRECT" in
    https://*)
        if ! ss -ltn 2>/dev/null | grep -q ':443'; then
            printf '\n\033[1;33m  ! نشانیِ سایت https است ولی روی این سرور چیزی به ۴۴۳ گوش نمی‌دهد.\033[0m\n'
            printf '    اگر کلودفلر (ابر نارنجی) یا لودبالانسری جلوی سرور است، درست است و کاری لازم نیست.\n'
            printf '    وگرنه سایت از بیرون باز نمی‌شود. یکی از این دو:\n'
            printf '      گواهی بگیرید : sudo DOMAIN=%s SSL=1 bash deploy/install.sh\n' "$HEALTH_HOST"
            printf "      یا http کنید  : sudo sed -i 's|^APP_URL=.*|APP_URL=http://%s|' %s/.env && sudo -u www-data php artisan config:cache\n" "$HEALTH_HOST" "$APP_DIR"
        fi
        ;;
esac

# ------------------------------------------------------------------ پایان ---
[ -n "$BUNDLE_DIR" ] && rm -rf "$BUNDLE_DIR"

printf '\n\033[1;32m✓ نصب کامل شد.\033[0m\n'
printf '  آدرس : %s\n' "$APP_URL"
printf '  مسیر : %s\n' "$APP_DIR"
printf '  دیتابیس: %s\n\n' "$DB"
printf 'پنل مدیریت: %s/admin\n' "$APP_URL"
printf '  ساخت کاربر مدیر (گذرواژه تعاملی پرسیده می‌شود، در history نمی‌ماند):\n'
printf '    cd %s && sudo -u www-data php artisan admin:create\n\n' "$APP_DIR"
if [ -n "$BUNDLE" ]; then
    printf 'نسخه‌ی نصب‌شده:\n'
    sed 's/^/  /' "$APP_DIR/RELEASE"
    printf '\nبه‌روزرسانی بعدی با بسته‌ی تازه:\n'
    printf '  tar -xzOf /root/kian-release-X.tar.gz ./deploy/install.sh | sudo BUNDLE=/root/kian-release-X.tar.gz SKIP_SYSTEM=1 bash\n\n'
else
    printf 'به‌روزرسانی بعدی (همیشه آخرین نسخه‌ی اسکریپت را می‌گیرد):\n'
    printf '  curl -fsSL %s | sudo SKIP_SYSTEM=1 bash\n\n' "$SELF_URL"
fi
