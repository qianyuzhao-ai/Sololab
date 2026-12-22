use serde::{Deserialize, Serialize};
use serde_json::Value;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize, uniffi::Record)]
pub struct UsageCost {
    pub amount: f64,
    pub currency: String,
}

impl UsageCost {
    pub(crate) fn parse(cost: &Value) -> Option<Self> {
        let amount = cost["amount"].as_f64()?;
        let currency = cost["currency"].as_str()?;
        (amount >= 0.0 && currency.len() == 3 && currency.bytes().all(|b| b.is_ascii_alphabetic()))
            .then(|| Self {
                amount,
                currency: currency.to_ascii_uppercase(),
            })
    }

    // usage_update.cost is a session total. Only attribute a delta with a known baseline.
    pub(crate) fn since(&self, previous: Option<&Self>, new_session: bool) -> Option<Self> {
        let base = match previous {
            Some(cost) if cost.currency == self.currency && cost.amount <= self.amount => {
                cost.amount
            }
            None if new_session => 0.0,
            _ => return None,
        };
        Some(Self {
            amount: self.amount - base,
            currency: self.currency.clone(),
        })
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize, uniffi::Record)]
pub struct TurnUsage {
    pub completed_at: f64,
    pub model: Option<String>,
    pub input: Option<u64>,
    pub cached_read: Option<u64>,
    pub output: Option<u64>,
    pub thought: Option<u64>,
    pub total: Option<u64>,
    pub cost: Option<UsageCost>,
}

impl TurnUsage {
    pub(crate) fn from_response(
        usage: &Value,
        model: Option<String>,
        cost: Option<UsageCost>,
    ) -> Self {
        let input = usage["inputTokens"].as_u64();
        let output = usage["outputTokens"].as_u64();
        Self {
            completed_at: std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap_or_default()
                .as_secs_f64(),
            model,
            input,
            cached_read: usage["cachedReadTokens"].as_u64(),
            output,
            thought: usage["thoughtTokens"].as_u64(),
            total: usage["totalTokens"]
                .as_u64()
                .or_else(|| input?.checked_add(output?)),
            cost,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn context_and_missing_metrics_are_not_token_totals() {
        let usage = |data: Value| TurnUsage::from_response(&data, None, None);
        let context = usage(json!({"used": 600, "size": 1000}));
        assert_eq!(context.total, None);
        assert_eq!(context.input, None);
        let partial = usage(json!({"inputTokens": 100, "outputTokens": 0, "cachedReadTokens": 80}));
        assert_eq!(partial.total, Some(100));
        assert_eq!(partial.thought, None);
        assert_eq!(
            usage(json!({"inputTokens": u64::MAX, "outputTokens": 2})).total,
            None
        );
    }

    #[test]
    fn session_cost_needs_an_unambiguous_baseline() {
        let cost = |amount, currency: &str| {
            UsageCost::parse(&json!({"amount": amount, "currency": currency})).unwrap()
        };
        let last = cost(5, "usd");
        assert_eq!(last.since(None, true), Some(cost(5, "USD")));
        assert_eq!(last.since(None, false), None);
        assert_eq!(
            last.since(Some(&cost(3, "USD")), false),
            Some(cost(2, "USD"))
        );
        assert_eq!(last.since(Some(&cost(7, "USD")), false), None);
        assert_eq!(last.since(Some(&cost(3, "EUR")), false), None);
    }
}
