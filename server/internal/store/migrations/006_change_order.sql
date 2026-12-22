-- Every change to a baby's data first takes a number here, in the same
-- transaction. Two changes to one baby then conflict, and the later one is
-- retried, so the numbers come out in the order the changes are saved.
ALTER TABLE babies ADD COLUMN IF NOT EXISTS last_change BIGINT DEFAULT 0;
