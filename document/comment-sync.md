# 评论同步（手动）

节目页下方的 Disqus 评论里，写 `🐰 小飞 | 喻舟 🐰` 可以更新这期的参与人，写 `🐶 话题 🐶` 可以更新话题。
这些指令由 `php artisan xcomment:sync`（`app/Console/Comment/Sync.php`）识别后写入数据库，并刷新首页和贡献记录页的缓存。

## 为什么要手动

服务器在国内（腾讯云）。`disqus.com` 的 DNS 被污染，换成真实 IP 直连，TLS 握手也会被重置，所以服务器自己连不上 Disqus API。
2021-07 迁服务器后，同步就停了，cron 里也没有了这个任务。现在改成需要时手动同步，借本机代理，通过 SSH 反向隧道转发。

## 怎么同步

在本机（有代理，HTTP 代理在 `127.0.0.1:7897`）执行：

```bash
ssh -o ExitOnForwardFailure=yes -R 17897:127.0.0.1:7897 zao /var/www/zao/scripts/sync-comments.sh
```

脚本 `scripts/sync-comments.sh` 会依次：

1. 检查代理隧道是否连得上 Disqus。
2. 备份 `programs`、`participants`、`program_participant`、`comments` 四张表到服务器的 `~/zao-backup/`，只保留最近 10 份。
3. 用 root 跑 `xcomment:sync`。每次最多拉 100 条，拉满就继续拉，直到拉完。
4. 列出本次新入库的评论，以及哪些带了话题、参与人指令。

## 注意

- 同步从库里最新一条评论的时间往后拉，只拉**已通过审核**的评论。
- 参与人指令是**整个替换**这期的参与人列表（`sync`），不是追加。
- 用 root 跑，是因为 `storage/logs` 下的日志文件归 root 所有。用 www-data 跑会因写不了日志，把真正的报错盖住。
- 想回滚，就用 `~/zao-backup/` 里对应的 `.sql` 文件导回这四张表。
