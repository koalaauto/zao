#!/bin/bash
#
# 手动同步 Disqus 评论（识别 🐰参与人🐰 / 🐶话题🐶 并更新节目）
#
# 服务器在国内，连不上 Disqus，需要借本机代理，通过 SSH 反向隧道转发。
# 在本机（有代理、7897 端口）执行：
#
#   ssh -o ExitOnForwardFailure=yes -R 17897:127.0.0.1:7897 zao /var/www/zao/scripts/sync-comments.sh
#
# 本机代理端口不是 7897 时，改 -R 后半段即可；服务器端口不是 17897 时，
# 用 PROXY_PORT=xxx 传入。详见 document/comment-sync.md
#
set -euo pipefail

APP=/var/www/zao
PROXY="http://127.0.0.1:${PROXY_PORT:-17897}"
BACKUP_DIR="$HOME/zao-backup"

cd "$APP"

# 1. 检查代理隧道（不带 key 访问 Disqus API 返回 400/403 即说明连通）
code=$(curl -s -m 20 -x "$PROXY" -o /dev/null -w '%{http_code}' \
    https://disqus.com/api/3.0/forums/details.json || true)
case "$code" in
    200|400|403) echo "[ok] 代理可用（HTTP $code）" ;;
    *) echo "[x] 通过 $PROXY 连不上 Disqus（HTTP $code）。是不是忘了加 -R 隧道，或本机代理没开？" >&2; exit 1 ;;
esac

# 2. 读数据库配置并备份会被改动的表
DB_HOST=$(grep -E '^DB_HOST=' .env | cut -d= -f2-)
DB_DATABASE=$(grep -E '^DB_DATABASE=' .env | cut -d= -f2-)
DB_USERNAME=$(grep -E '^DB_USERNAME=' .env | cut -d= -f2-)
export MYSQL_PWD=$(grep -E '^DB_PASSWORD=' .env | cut -d= -f2-)
sql() { mysql -N -h "$DB_HOST" -u "$DB_USERNAME" "$DB_DATABASE" -e "$1"; }

mkdir -p "$BACKUP_DIR"
backup="$BACKUP_DIR/before-comment-sync-$(date +%Y%m%d-%H%M%S).sql"
mysqldump -h "$DB_HOST" -u "$DB_USERNAME" "$DB_DATABASE" \
    programs participants program_participant comments > "$backup"
echo "[ok] 已备份到 $backup"
# 只保留最近 10 份备份
ls -1t "$BACKUP_DIR"/before-comment-sync-*.sql | tail -n +11 | xargs -r rm -f

# 3. 同步（每次最多拉 100 条，拉满就继续拉）
start_id=$(sql "SELECT COALESCE(MAX(id),0) FROM comments")
for i in $(seq 1 50); do
    prev=$(sql "SELECT COALESCE(MAX(id),0) FROM comments")
    # 用 root 跑：storage/logs 下的日志文件归 root 所有（每天的 bing 封面任务是 root 跑的）
    sudo -n env https_proxy="$PROXY" HTTPS_PROXY="$PROXY" php artisan xcomment:sync
    now=$(sql "SELECT COALESCE(MAX(id),0) FROM comments")
    [ $((now - prev)) -lt 100 ] && break
done

# 4. 汇总
echo
echo "本次新入库评论：$(sql "SELECT COUNT(*) FROM comments WHERE id > $start_id") 条"
echo "（带 话题/参与人 指令的会更新对应节目）"
mysql -t -h "$DB_HOST" -u "$DB_USERNAME" "$DB_DATABASE" -e "
    SELECT program_date AS 节目, author_name AS 作者,
           has_topic AS 话题, has_participant AS 参与人,
           LEFT(REPLACE(message, '\n', ' '), 40) AS 内容
    FROM comments WHERE id > $start_id ORDER BY id"
