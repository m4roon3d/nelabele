-- =====================================================================
-- NelaBele – schema changes since the first version.
-- Safe to run any number of times; the load workflow runs it every time,
-- after nelabele_schema.sql (first run only) and before api.sql.
-- =====================================================================

-- Map points for areas that have no boundary yet (from OpenStreetMap)
ALTER TABLE nelabele.geo_area ADD COLUMN IF NOT EXISTS point geometry(Point, 4326);
ALTER TABLE nelabele.geo_area ADD COLUMN IF NOT EXISTS point_source text;
CREATE INDEX IF NOT EXISTS geo_area_point_gix ON nelabele.geo_area USING gist (point);

-- Who logged a market rate (the token's subject), for manual entries
ALTER TABLE nelabele.rate_observation ADD COLUMN IF NOT EXISTS entered_by text;

-- Districts covered: Bengaluru's three, then the neighbouring ones
ALTER TABLE nelabele.geo_area DROP CONSTRAINT IF EXISTS geo_area_district_check;
ALTER TABLE nelabele.geo_area ADD CONSTRAINT geo_area_district_check
  CHECK (district IN ('Bangalore Urban', 'Bangalore Rural', 'Ramanagara', 'Tumakuru', 'Kolar', 'Chikkaballapura'));

-- City-wide price trend (NHB RESIDEX), shown beside guidance values
CREATE TABLE IF NOT EXISTS nelabele.city_trend (
  city        text PRIMARY KEY,
  period      text NOT NULL,          -- e.g. 'Jul–Sep 2025'
  yoy_pct     numeric(5,1) NOT NULL,  -- change over the same quarter a year earlier
  measure     text NOT NULL,          -- e.g. 'NHB RESIDEX, assessment prices'
  source_url  text NOT NULL,
  updated_on  date NOT NULL DEFAULT current_date
);
ALTER TABLE nelabele.city_trend ENABLE ROW LEVEL SECURITY;

-- Prices quoted in published market reports (e.g. ANAROCK), kept apart from listings
INSERT INTO nelabele.source (code, name, notes)
VALUES ('published', 'Published market reports', 'Average quoted prices from research reports; figure and link only')
ON CONFLICT (code) DO NOTHING;

-- Asking rents per locality (published averages), for rental yield on apartment cards
CREATE TABLE IF NOT EXISTS nelabele.rent_observation (
  id               bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  geo_area_id      bigint NOT NULL REFERENCES nelabele.geo_area(id),
  property_type    nelabele.property_type NOT NULL DEFAULT 'apartment',
  rent_per_sqft    numeric(8,2) NOT NULL CHECK (rent_per_sqft > 0),   -- ₹ per sq ft per month
  observed_on      date NOT NULL,
  label            text NOT NULL,
  source_url       text NOT NULL,
  report           text NOT NULL
);
CREATE INDEX IF NOT EXISTS rent_observation_area ON nelabele.rent_observation (geo_area_id);
ALTER TABLE nelabele.rent_observation ENABLE ROW LEVEL SECURITY;

-- Price trends published as a series (e.g. Square Yards' quarterly averages for a
-- locality), for the growth view. Kept apart from rate_observation so a quarterly
-- series doesn't count as several separate market observations.
CREATE TABLE IF NOT EXISTS nelabele.price_trend (
  id               bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  geo_area_id      bigint NOT NULL REFERENCES nelabele.geo_area(id),
  property_type    nelabele.property_type NOT NULL,
  rate_per_sqft    numeric(10,2) NOT NULL CHECK (rate_per_sqft > 0),
  period_end       date NOT NULL,
  series           text NOT NULL,     -- one publisher's figure for one place, e.g. 'Square Yards quarterly … for Jayanagar'
  source_url       text NOT NULL,
  UNIQUE (geo_area_id, property_type, series, period_end)
);
CREATE INDEX IF NOT EXISTS price_trend_area ON nelabele.price_trend (geo_area_id);
ALTER TABLE nelabele.price_trend ENABLE ROW LEVEL SECURITY;
