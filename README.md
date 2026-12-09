# linux-server-ops

Configuration files and Bash scripts adapted from the ones I use to run a Python web app (Flask + Gunicorn + PostgreSQL + Redis) on my **Debian** lab server: SSH hardening, fail2ban, Nginx reverse proxy, systemd services, cron jobs, log rotation, **encrypted backups with a restore test**, health checks and Telegram alerts.

For this public repository, names and paths are generic (`webapp`, `/srv/webapp`) and every setting lives in one file, `ops.env` (never in Git).

> **How it was made.** I designed the setup and the rules and wrote the files with an AI coding assistant. I installed the original versions on my lab server myself. The comments keep the real problems I met and why each line is there.

## What is inside

| Folder | File | What it does |
|---|---|---|
| `ssh/` | `10-hardening.conf` | No root login, keys only, 3 tries max. Named `10-` so a hosting provider's `50-cloud-init.conf` cannot turn passwords back on |
| `fail2ban/` | `sshd-systemd.local` | fail2ban reads SSH failures from journald (no `auth.log` on recent Debian) |
| `nginx/` | `rate-limit.conf` | 10 requests/s per IP, hides the Nginx version |
| | `webapp.conf` | Reverse proxy to Gunicorn, static files, WebSocket (Socket.IO) with sticky sessions |
| `systemd/` | `webapp.service` | Gunicorn service: sandboxed (`NoNewPrivileges`, `ProtectSystem`…), starts after its real dependencies, restarts every 3 s without giving up |
| | `webapp-engine@.service` | Template unit, one process per shard (`@0`, `@1`…), higher CPU priority |
| | `nginx-override.conf` | Drop-in: 60 s at stop so WebSockets close cleanly |
| `cron/` | `crontab.example` | Backup at 03:00, backup age every hour, health every 5 min |
| `logrotate/` | `webapp` | 30 days of compressed logs for the cron jobs |
| `scripts/` | `backup_db.sh` | `pg_dump -Fc` → integrity check → GPG encryption (public key only on the server) → off-site copy with rclone (encrypted files only) → 30-day retention |
| | `restore_db.sh` | Decrypts and restores; refuses to overwrite a database not named `*_test` without `--confirm-production` |
| | `check_backup_age.sh` | Alerts when no backup ran (server off, cron stopped), then says "recovered" |
| | `check_health.sh` | Calls `/health`; alerts after 2 failures in a row only, then says "recovered" |
| | `alert.sh` | Telegram alert; token hidden from `ps`; e-mails and phone numbers masked; no alert storm |
| | `ops-mode.sh` | Switches a small VM between "code" (database only) and "full" mode to save RAM |

## Security rules followed

- No secret in Git: only `ops.env.example`. Passwords go to a temporary `.pgpass` (mode 600), never on the command line.
- A backup never leaves the server unencrypted. The GPG private key is not on the server.
- Services run as a normal user, with systemd sandboxing.
- Alerts never contain e-mails or phone numbers.

## Quick start (Debian 12/13)

```bash
sudo adduser --disabled-password --gecos "" webapp   # service account
sudo -u webapp mkdir -p /home/webapp/logs
sudo git clone <this repository> /srv/ops
sudo mkdir -p /etc/webapp
sudo install -o webapp -g webapp -m 600 /srv/ops/ops.env.example /etc/webapp/ops.env
sudo nano /etc/webapp/ops.env                       # fill in your values
sudo -u webapp /srv/ops/scripts/backup_db.sh        # first backup
sudo -u webapp /srv/ops/scripts/restore_db.sh /home/webapp/backups/<file> webapp_test   # prove it restores
sudo crontab -u webapp /srv/ops/cron/crontab.example
```

Each config file starts with its install path and the command to check it (`sshd -t`, `nginx -t`, `logrotate -d`).

## What was checked

- All scripts pass **ShellCheck** with no warning.
- On a throw-away PostgreSQL 16 database: backup → GPG encryption → restore into `*_test` worked; a missing table, a wrong password and "encryption required but no key" all stop with an alert; restoring into a non-test database is refused.
- `systemd-analyze verify` on both units: no error except the app binary, which does not exist on the test machine.
- The generic versions have not run in production.

---

<details>
<summary>🇫🇷 Version française</summary>

# linux-server-ops

Fichiers de configuration et scripts Bash adaptés de ceux que j'utilise pour faire tourner une application web Python (Flask + Gunicorn + PostgreSQL + Redis) sur mon serveur de labo **Debian** : durcissement SSH, fail2ban, Nginx en proxy inverse, services systemd, tâches cron, rotation des journaux, **sauvegardes chiffrées avec test de restauration**, contrôles de santé et alertes Telegram.

Pour ce dépôt public, les noms et les chemins sont génériques (`webapp`, `/srv/webapp`) et tous les réglages sont dans un seul fichier, `ops.env` (jamais dans Git).

> **Comment c'est fait.** J'ai conçu l'installation et les règles, et j'ai écrit les fichiers avec un assistant de code IA. J'ai installé moi-même les versions d'origine sur mon serveur de labo. Les commentaires gardent les vrais problèmes rencontrés et la raison de chaque ligne.

## Contenu

| Dossier | Fichier | Rôle |
|---|---|---|
| `ssh/` | `10-hardening.conf` | Pas de connexion root, clés seulement, 3 essais maximum. Nommé `10-` pour qu'un `50-cloud-init.conf` de l'hébergeur ne remette pas les mots de passe |
| `fail2ban/` | `sshd-systemd.local` | fail2ban lit les échecs SSH dans journald (pas de `auth.log` sur les Debian récents) |
| `nginx/` | `rate-limit.conf` | 10 requêtes/s par IP, version de Nginx cachée |
| | `webapp.conf` | Proxy inverse vers Gunicorn, fichiers statiques, WebSocket (Socket.IO) avec sessions collantes |
| `systemd/` | `webapp.service` | Service Gunicorn : isolé (`NoNewPrivileges`, `ProtectSystem`…), démarre après ses vraies dépendances, relance toutes les 3 s sans abandonner |
| | `webapp-engine@.service` | Unité modèle, un processus par shard (`@0`, `@1`…), priorité CPU plus haute |
| | `nginx-override.conf` | Complément : 60 s à l'arrêt pour fermer proprement les WebSocket |
| `cron/` | `crontab.example` | Sauvegarde à 3 h, âge de la sauvegarde chaque heure, santé toutes les 5 min |
| `logrotate/` | `webapp` | 30 jours de journaux compressés pour les tâches cron |
| `scripts/` | `backup_db.sh` | `pg_dump -Fc` → contrôle d'intégrité → chiffrement GPG (clé publique seulement sur le serveur) → copie externe avec rclone (fichiers chiffrés seulement) → conservation 30 jours |
| | `restore_db.sh` | Déchiffre et restaure ; refuse d'écraser une base qui ne s'appelle pas `*_test` sans `--confirm-production` |
| | `check_backup_age.sh` | Alerte quand aucune sauvegarde n'a tourné (serveur éteint, cron arrêté), puis dit « rétabli » |
| | `check_health.sh` | Appelle `/health` ; alerte seulement après 2 échecs de suite, puis dit « rétabli » |
| | `alert.sh` | Alerte Telegram ; jeton caché de `ps` ; e-mails et numéros masqués ; pas de rafale d'alertes |
| | `ops-mode.sh` | Bascule une petite VM entre le mode « code » (base seule) et le mode « complet » pour économiser la RAM |

## Règles de sécurité suivies

- Aucun secret dans Git : seulement `ops.env.example`. Les mots de passe vont dans un `.pgpass` temporaire (mode 600), jamais sur la ligne de commande.
- Une sauvegarde ne quitte jamais le serveur sans être chiffrée. La clé privée GPG n'est pas sur le serveur.
- Les services tournent avec un utilisateur normal, isolés par systemd.
- Les alertes ne contiennent jamais d'e-mail ni de numéro de téléphone.

## Démarrage rapide

Voir les commandes de la version anglaise ci-dessus. Chaque fichier de configuration commence par son chemin d'installation et la commande pour le vérifier (`sshd -t`, `nginx -t`, `logrotate -d`).

## Ce qui a été vérifié

- Tous les scripts passent **ShellCheck** sans aucune remarque.
- Sur une base PostgreSQL 16 jetable : sauvegarde → chiffrement GPG → restauration dans `*_test` a marché ; une table manquante, un mauvais mot de passe et « chiffrement exigé sans clé » s'arrêtent avec une alerte ; la restauration dans une base qui n'est pas de test est refusée.
- `systemd-analyze verify` sur les deux unités : aucune erreur, sauf le programme de l'application, absent de la machine de test.
- Les versions génériques n'ont pas tourné en production.

</details>
