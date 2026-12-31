const { createForecastService } = require('../services/forecastService');

function createDemandForecastAgent(db) {
  const generateForecasts = createForecastService(db);

  return {
    name: 'DemandForecastAgent',
    async run({ shopUid, inventoryItems, windowDays = 21, weights, now }) {
      const forecasts = await generateForecasts({
        shopUid,
        inventoryItems,
        windowDays,
        weights,
        now,
      });
      return {
        agent: 'DemandForecastAgent',
        forecasts,
      };
    },
  };
}

module.exports = { createDemandForecastAgent };
