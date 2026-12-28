-- For the version that sells points (2026-12-25).

-- What requests under way have taken from their accounts (`ledger.ts › reserve`): each comes back, less what the
-- request cost, once that is known. `least` is what it has cost from the moment OpenAI is asked, charged for one never
-- heard of again (`tidy`).
CREATE TABLE holds (
  id TEXT PRIMARY KEY,
  account TEXT NOT NULL,
  kind TEXT NOT NULL,
  amount INTEGER NOT NULL,
  least INTEGER NOT NULL,
  created_at INTEGER NOT NULL
) WITHOUT ROWID;

-- What AI wrote or drew that someone reported, to be looked at (README, Reports): kept for 90 days, with nothing that
-- leads back to who sent it. That is why it has no account, and the day alone rather than the time, which could be laid
-- beside the ledger's. `key` is the library's entry it was, if it was one, withheld from everyone else until looked at.
CREATE TABLE reports (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  day TEXT NOT NULL,
  kind TEXT NOT NULL,
  key TEXT,
  content TEXT NOT NULL,
  note TEXT
);
CREATE INDEX reports_day ON reports (day);
ALTER TABLE library ADD COLUMN entry_withheld INTEGER NOT NULL DEFAULT 0;
ALTER TABLE library ADD COLUMN picture_withheld INTEGER NOT NULL DEFAULT 0;

-- Purchases outlive the account they were for, which is then left out ('' for `account`), so that nothing is credited
-- twice. `install` is the App Store's number for the download a purchase that cost nothing was made in, by which a day's
-- points for such purchases are counted (`routes.ts › purchase`).
ALTER TABLE purchases ADD COLUMN install TEXT;
CREATE INDEX purchases_account ON purchases (account);
CREATE INDEX purchases_time ON purchases (created_at);
