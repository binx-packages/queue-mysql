# queue_mysql

The jobs of BinX's [queue](https://github.com/binx-packages/queue) package, kept in MySQL or MariaDB, written in BinX.

```sh
binx add github.com/binx-packages/queue
binx add github.com/binx-packages/queue-mysql
```

```
import queue
import queue_mysql

fn send_receipt(j: queue.Job) -> ! {
  print("receipt for order {j.payload}")
}

fn main() -> ! {
  let s = queue_mysql.on_mysql("mysql://shop:secret@127.0.0.1:3306/shop")?

  queue.push(s, queue.job("send_receipt", "1043").on_queue("emails"))?

  queue.worker(s)
    .handle("send_receipt", send_receipt)
    .serve("emails", 4)
    .run()
}
```

Everything the queue does works the same on this store: delays, priorities, unique jobs, retries with backoff, chains, batches, workflows, rate limits, schedules, pausing, results and progress, the dashboard, and `queue.fake()` in tests. Changing from PostgreSQL, SQLite or Redis to MySQL is changing the line that makes the store.

## Contents

- [Making the store](#making-the-store)
- [Jobs in your transaction](#jobs-in-your-transaction)
- [How it keeps jobs](#how-it-keeps-jobs)
- [Waking workers](#waking-workers)
- [Compared with other database queues](#compared-with-other-database-queues)
- [Tests](#tests)
- [License](#license)

## Making the store

| | |
|---|---|
| `queue_mysql.on_mysql(url)?` | A pool of 8 connections to the server at `url` (as the [mysql](https://github.com/binx-packages/mysql) package reads it: `mysql://user:password@host:port/database`, with `ssl_mode`, time limits and the rest), and the tables made if they aren't there. A server that's down, or a user that may not make tables, fails here with the server's reason. `store.close()` closes the pool. |
| `queue_mysql.store(conn)` | The store on a connection you made and close yourself: a pool, one connection, or a transaction's connection. |
| `queue_mysql.install(conn)?` | Makes the tables. Safe to run again, and cheap: when they're already this version, it only reads it. |
| `queue_mysql.schema()` | The SQL that makes the tables, to put in a migration instead. |

Needs **MySQL 8.0** or **MariaDB 10.6** or newer: both have `SKIP LOCKED`.

## Jobs in your transaction

Push with the transaction's connection, and the job is saved with the rest of your data or not at all:

```
db.transaction(fn(tx: mysql.Conn) -> ! {
  tx.exec("insert into orders (id, total) values (?, ?)", ["1043", "42.50"])?
  queue.push(queue_mysql.store(tx), queue.job("send_receipt", "1043"))?
})?
```

If the transaction rolls back, the receipt is never sent for an order that doesn't exist. This is the "transactional outbox" other systems build by hand.

MySQL commits an open transaction the moment another one starts. So on a transaction's connection, whatever the store needs a transaction for (taking jobs, locks, counters, lists) runs inside yours, never in one of its own: your transaction is never committed behind your back.

## How it keeps jobs

| Table | Holds |
|---|---|
| `binx_jobs` | Every job, whatever its state: ready, running, done, dead or cancelled |
| `binx_queue_kv` | Locks, counters, values and lists with a time to live, for limits, batches, sequences and `on_one_server` |
| `binx_queue_meta` | The tables' version |

- **Taking jobs.** A worker takes the due jobs of its queue with `SELECT ... FOR UPDATE SKIP LOCKED`, lowest priority first, then the earliest due, then the lowest id. It marks them running in the same transaction. Two workers never take the same job, and neither waits for the other: each passes by the rows the other has locked.
- **Unique jobs.** A unique index on the key being held. A second push with the same key gives the id of the job that holds it.
- **Clocks.** Times are Unix milliseconds from the **server's** clock (`now(3)`), so workers on machines whose clocks differ still agree on when a job is due.
- **Text.** Text is compared exactly (`utf8mb4_bin`): `Emails` and `emails` are two queues, as on every other store. Queue names and kinds are up to 255 characters, unique keys up to 512; MySQL's strict mode refuses longer ones with Invalid.

## Waking workers

MySQL has no notifications like PostgreSQL's `LISTEN/NOTIFY`:

- Workers in the same program as the push are woken at once.
- Workers in other programs find new jobs on their timer (`poll_every`, a second by default). Make it shorter for less wait, at the cost of more queries.
- To wake every program at once, keep the jobs in PostgreSQL, or in Redis with [queue-redis](https://github.com/binx-packages/queue-redis).

## Compared with other database queues

As of December 2026, on MySQL. "—" means not built in.

| | queue_mysql | Laravel (database) | Solid Queue (Rails) |
|---|---|---|---|
| Jobs taken with `SKIP LOCKED` | ✅ | ✅ (MySQL 8) | ✅ |
| Pushed in the same transaction as your data | ✅ | ✅ | ✅ (in your database) |
| Delays | ✅ | ✅ | ✅ |
| Priorities per job | ✅ | — (queues in order) | ✅ |
| Unique jobs | ✅ | ✅ (through the cache) | — |
| Retries with backoff, dead jobs kept | ✅ | ✅ | ✅ |
| Rescue of jobs whose worker died | ✅ | ✅ | ✅ |
| Workers woken when a job arrives | ✅ (same program) | — (polls) | — (polls) |
| Chains and batches | ✅ | ✅ | — |
| Workflows (dependencies) | ✅ | — | — |
| Rate limits, without overlapping | ✅ | ✅ | ✅ (concurrency limits) |
| Schedules (cron) | ✅ | ✅ | ✅ |
| Results and progress | ✅ | — | — |
| Dashboard | ✅ | — (Horizon needs Redis) | ✅ (Mission Control) |
| The same API on PostgreSQL, SQLite and Redis | ✅ | ✅ | PostgreSQL, SQLite |

## Tests

```sh
./test.sh            # MySQL 8.4 in Docker, 100% coverage required
./test.sh --all      # MySQL 8.0, 8.4 and 9, MariaDB 10.6, 10.11, 11.4 and 11.8
```

The store passes the queue's own `queue.check_store`, the same checks every store passes, on a pool and on one connection. Further tests cover:

- two programs' workers sharing jobs, each job run once;
- workers woken at once in their program, and on their timer from another;
- jobs pushed in a transaction that rolls back or commits;
- the store used inside your transaction without committing it;
- a user who may not make tables, and a server that's down;
- values whose time is over.

## License

Apache-2.0: see [LICENSE](LICENSE) and [NOTICE](NOTICE).
