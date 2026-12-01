-- How long a card lives once posted, chosen by the sender: 1, 7, 30 or 365 days.
ALTER TABLE postcards ADD COLUMN lifetime_days INTEGER NOT NULL DEFAULT 365;
