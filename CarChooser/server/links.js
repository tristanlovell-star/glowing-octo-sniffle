// Pre-filled search links. None of these sites offers a search API, so the
// app builds the URL and she opens it herself. Each link also carries the
// filters in words, in case a site changes its URL format.

const enc = encodeURIComponent;

// carsales has path-style search pages for make, model, state, fuel and
// price. There is no path for a range of years, so that filter is left to her
// unless the range is a single year.
export function carsalesUrl(car, { yearFrom, yearTo, maxPrice }) {
  const year = yearFrom === yearTo ? `${yearFrom}/` : '';
  const fuel = car.search.fuel ? `${car.search.fuel.toLowerCase()}-fueltype/` : '';
  return `https://www.carsales.com.au/cars/${year}${car.search.carsalesSlug}/victoria-state/${fuel}under-${maxPrice}/`;
}

export function marketplaceUrl(car, { yearFrom, yearTo, maxPrice }) {
  const params = new URLSearchParams({
    query: car.search.keywords,
    maxPrice: String(maxPrice),
    minYear: String(yearFrom),
    maxYear: String(yearTo),
    exact: 'false',
  });
  return `https://www.facebook.com/marketplace/melbourne/search?${params}`;
}

// RedBook lists every year and version of a model with its price range.
export function redbookUrl(car) {
  const plus = (t) => enc(t).replace(/%20/g, '+');
  return `https://www.redbook.com.au/cars/results/?q=(C.Make.${plus(car.make)}._.Model.${plus(car.search.redbookModel)}.)`;
}

export function dealerSearchUrl(car, { yearFrom, yearTo, postcode }) {
  const q = `used ${yearFrom}..${yearTo} ${car.search.keywords} for sale dealer near ${postcode} VIC`;
  return `https://www.google.com/search?q=${enc(q)}`;
}

export function dealerMapUrl(car, postcode) {
  return `https://www.google.com/maps/search/${enc(`${car.make} dealer near ${postcode} VIC`)}`;
}

export function linksFor(result, answers) {
  const { car, yearFrom, yearTo } = result;
  const maxPrice = Math.round((answers.budget * (answers.budgetFlex === 'stretch' ? 1.1 : 1)) / 500) * 500;
  const f = { yearFrom, yearTo, maxPrice, postcode: answers.postcode };
  const years = yearFrom === yearTo ? `${yearFrom}` : `${yearFrom} to ${yearTo}`;
  return {
    filters: `${car.make} ${car.model}, ${years}, up to $${maxPrice.toLocaleString('en-AU')}, Victoria`,
    years,
    carsales: carsalesUrl(car, f),
    marketplace: marketplaceUrl(car, f),
    redbook: redbookUrl(car, f),
    dealers: dealerSearchUrl(car, f),
    testDriveMap: dealerMapUrl(car, answers.postcode),
  };
}
