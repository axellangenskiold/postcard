-- The address lines on the back of the card ("Dear friend, …"), up to three lines.
ALTER TABLE postcards ADD COLUMN address TEXT NOT NULL DEFAULT '';
