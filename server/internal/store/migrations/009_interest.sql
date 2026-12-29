-- When this account asked, from the website, to hear about the bedside button.
ALTER TABLE users ADD COLUMN IF NOT EXISTS button_interest_at TIMESTAMPTZ
