ALTER TABLE accounts ADD COLUMN tier TEXT NOT NULL DEFAULT 'standard'
  CHECK (tier IN ('standard', 'premium'));
