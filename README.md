## AdmiralDB

> Lightweight, native cross-engine database manager built with Free Pascal & Lazarus (Win64). Supports SQLite, MySQL, MariaDB, and PostgreSQL with virtual data grids, async queries, SSH tunneling, and prod safety guards.

Designed for minimal memory overhead and snappy responsiveness, AdmiralDB manages **SQLite**, **MySQL**, **MariaDB**, and **PostgreSQL** databases through a clean multi-tab workspace without the bloat of browser-based or JVM-based clients.

---

## Features

- **Cross-Engine Support** — Native-style driver architecture supporting SQLite, MySQL, MariaDB, and PostgreSQL.
- **Lazy-Loading Object Explorer** — Browse connections, schemas, tables, views, and functions efficiently with instant filtering.
- **Multi-Tab SQL Query Editor** — Execute single queries (`F9` / `Ctrl+Enter`), multi-statement scripts (`Ctrl+Shift+F9`), `EXPLAIN` plans, manual transactions (`BEGIN` / `COMMIT` / `ROLLBACK`), and built-in SQL formatting.
- **Non-Blocking Background Execution** — Queries run on dedicated `TThread` workers so the UI stays responsive and long-running statements can be cancelled cleanly (`Esc`).
- **High-Performance Virtual Data Grid** — `OwnerData` virtual `TListView` with pagination, quick `WHERE` filtering, column sorting, and zero-allocation row rendering for large result sets.
- **Streaming CSV Export** — Background CSV export worker with live progress reporting and cancellation support.
- **Object Inspector** — Side panel displaying summary metadata, column definitions, indexes/foreign keys, and generated `CREATE TABLE` DDL.
- **Production Safety Guard** — Environment color badges (`DEV` / `STAGING` / `PRODUCTION`) and mandatory database-name confirmation dialogs before destructive SQL operations (`DROP`, `TRUNCATE`, mass `UPDATE`/`DELETE` without `WHERE`) on production connections.
- **Security & Tunneling** — Integrated OpenSSH local port forwarding configuration, SSL/TLS modes, and Windows Credential Manager integration for storing passwords securely.
- **Configurable Audio Notifications** — Optional BASS audio feedback for query completion, errors, and production warnings.

---

## Tech Stack

- **Language:** Object Pascal (`{$mode objfpc}{$H+}`)
- **Framework:** Lazarus LCL (Win32 widgetset)
- **Target:** Windows x86_64 (`win64`)
- **UI Styling:** Custom Win32 GDI light theme (`uWin32LightStyle`)
- **Local Workspace Storage:** SQLite (`uWorkspaceStore`)

---

## Project Structure

```text
AdmiralDB/
├── NaviClone.lpr                # Main entry point (rename to AdmiralDB.lpr as needed)
├── NaviClone.lpi                # Lazarus project configuration
└── src/
    ├── core/                    # Config, constants, safety guard, workspace store, credential vault
    ├── drivers/                 # Engine factory & database driver implementations
    ├── dialects/                # SQL dialects (SQLite, MySQL/MariaDB, PostgreSQL)
    ├── libs/                    # Native/third-party library wrappers (e.g. audio)
    ├── workers/                 # Async TThread workers (query execution, CSV export)
    └── gui/
        ├── uMainForm.*          # Main multi-tab workspace form
        ├── uWin32LightStyle.pas # Custom Win32 light theme helper
        ├── dialogs/             # Connection properties, options, production confirm dialogs
        └── frames/              # Object Explorer, Object Info, Query Tab, Virtual Data Grid

```


## Building from Source

### Prerequisites

* **Lazarus IDE** 3.6+ (with Free Pascal 3.2.2+) targeting `x86_64-win64`
* Required client libraries (`.dll`) placed alongside the executable or in system `PATH` depending on the engines you use (e.g., `sqlite3.dll`, `libmariadb.dll` / `libmysql.dll`, `libpq.dll`)

### Compile

1. Open the `.lpi` project file in Lazarus.
2. Select the **Release** or **Debug** build mode.
3. Build via **Run → Build** (`Shift+F9`).
* Release binary output: `bin\win64\Release\`
* Debug binary output: `bin\win64\Debug\`



## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `Ctrl+Shift+N` | New database connection |
| `Ctrl+N` | New query tab |
| `Ctrl+W` | Close active tab |
| `F9` / `Ctrl+Enter` | Execute selected SQL or full editor |
| `Ctrl+Shift+F9` | Execute multi-statement SQL script |
| `Esc` | Cancel running query |
| `F5` | Refresh selected Object Explorer node |
| `Ctrl+O` / `Ctrl+S` | Open / Save `.sql` file |



## License

Add your preferred license here (e.g., MIT License).

