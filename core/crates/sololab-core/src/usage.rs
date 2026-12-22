use super::Engine;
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

// pi-acp's built-in /session returns cumulative counters. Ignore all other
// lines (notably session file paths) and never treat context size as usage.
#[derive(Debug, PartialEq)]
pub(crate) struct PiTokens {
    input: u64,
    output: u64,
    read: u64,
    write: u64,
    total: u64,
}

impl PiTokens {
    pub fn parse(report: &str) -> Option<Self> {
        let line = report.lines().find_map(|s| s.strip_prefix("Tokens: "))?;
        let mut fields = line.split(", ");
        let mut counter = |prefix: &str| fields.next()?.strip_prefix(prefix)?.parse::<u64>().ok();
        let tokens = Self {
            input: counter("in ")?,
            output: counter("out ")?,
            read: counter("cache read ")?,
            write: counter("cache write ")?,
            total: counter("total ")?,
        };
        (fields.next().is_none()
            && tokens
                .input
                .checked_add(tokens.read)?
                .checked_add(tokens.write)?
                .checked_add(tokens.output)?
                == tokens.total)
            .then_some(tokens)
    }

    pub fn since(&self, before: &Self) -> Option<Value> {
        let read = self.read.checked_sub(before.read)?;
        let input = self
            .input
            .checked_sub(before.input)?
            .checked_add(read)?
            .checked_add(self.write.checked_sub(before.write)?)?;
        let output = self.output.checked_sub(before.output)?;
        let total = self.total.checked_sub(before.total)?;
        Some(serde_json::json!({
            "inputTokens":input, "cachedReadTokens":read,"outputTokens":output,"totalTokens":total
        }))
    }
}

// Grok's top-level _meta.totalTokens is cumulative and its flat input/output
// describe only the last model call. Only the nested prompt ledger is per turn.
pub(crate) fn response_usage(provider: super::Provider, result: &Value) -> &Value {
    if provider == super::Provider::Grok && !result["usage"].is_object() {
        let ledger = &result["_meta"]["usage"];
        if ledger["usageIsIncomplete"] != true {
            return ledger;
        }
    }
    &result["usage"]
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
            thought: usage["thoughtTokens"]
                .as_u64()
                .or_else(|| usage["reasoningTokens"].as_u64()),
            total: usage["totalTokens"]
                .as_u64()
                .or_else(|| input?.checked_add(output?)),
            cost,
        }
    }
}

#[derive(Debug, uniffi::Record)]
pub struct QuotaWindow {
    pub remaining: f64,
    pub resets_at: Option<String>,
}

#[derive(Debug, uniffi::Record)]
pub struct QuotaPool {
    pub id: String,
    pub label: Option<String>,
    pub five_hour: Option<QuotaWindow>,
    pub weekly: Option<QuotaWindow>,
}

// ACP quota/status reports account limits, independent of per-session context usage.
// Primary can be weekly. Only a known duration identifies the corresponding column.
pub(crate) fn parse_quota(snapshot: &Value) -> Result<Vec<QuotaPool>, String> {
    let mut result = Vec::new();
    for pool in snapshot["pools"].as_array().ok_or("ACP 额度数据格式异常")? {
        let id = pool["poolId"].as_str().ok_or("ACP 额度缺少分组")?;
        let mut row = QuotaPool {
            id: id.into(),
            label: pool["label"].as_str().map(String::from),
            five_hour: None,
            weekly: None,
        };
        for meter in pool["meters"].as_array().ok_or("ACP 额度缺少计量信息")? {
            let column = match meter["window"].as_str() {
                Some("PT5H" | "PT300M") => &mut row.five_hour,
                Some("P7D" | "P1W" | "PT168H") => &mut row.weekly,
                _ => continue,
            };
            if let Some(used) = meter["usedPercent"]
                .as_f64()
                .filter(|n| n.is_finite() && *n >= 0.0)
            {
                *column = Some(QuotaWindow {
                    remaining: (100.0 - used).max(0.0) / 100.0,
                    resets_at: meter["resetsAt"].as_str().map(String::from),
                });
            }
        }
        if row.five_hour.is_some() || row.weekly.is_some() {
            result.push(row);
        }
    }
    Ok(result)
}

// The Grok Shell billing period can also be monthly. A spend cap or
// auto-top-up budget is not the weekly coding allowance.
pub(crate) fn parse_grok_quota(snapshot: &Value) -> Result<Vec<QuotaPool>, String> {
    let config = &snapshot["config"];
    let period = &config["currentPeriod"];
    if period["type"] != "USAGE_PERIOD_TYPE_WEEKLY" {
        return Err("Grok ACP 未上报每周额度".into());
    }
    let used = config["creditUsagePercent"]
        .as_f64()
        .filter(|v| v.is_finite() && *v >= 0.0)
        .ok_or("Grok ACP 未上报额度使用比例")?;
    Ok(vec![QuotaPool {
        id: "grok".into(),
        label: None,
        five_hour: None,
        weekly: Some(QuotaWindow {
            remaining: (100.0 - used).max(0.0) / 100.0,
            resets_at: period["end"].as_str().map(String::from),
        }),
    }])
}

// Antigravity's ACP /usage is a Markdown report. Only consume explicit
// remaining percentages inside the Quota section, never context or token totals.
pub(crate) fn parse_agy_quota(report: &str) -> Result<Vec<QuotaPool>, String> {
    let mut rows: Vec<QuotaPool> = Vec::new();
    let mut in_quota = false;
    for line in report.lines().map(str::trim) {
        if line.starts_with('#') {
            in_quota = line.trim_start_matches('#').trim() == "Quota";
            continue;
        }
        if !in_quota {
            continue;
        }
        let Some(item) = line.strip_prefix("- ") else {
            continue;
        };
        if let Some(name) = item.strip_prefix("**").and_then(|s| s.strip_suffix("**")) {
            rows.push(QuotaPool {
                id: name.into(),
                label: Some(name.into()),
                five_hour: None,
                weekly: None,
            });
            continue;
        }
        let Some(row) = rows.last_mut() else {
            continue;
        };
        let Some((window, value)) = item.split_once(" Limit Remaining:") else {
            continue;
        };
        let Some((percent, reset)) = value.trim().split_once('%') else {
            continue;
        };
        let Ok(percent) = percent.trim().parse::<f64>() else {
            continue;
        };
        if !(0.0..=100.0).contains(&percent) {
            continue;
        }
        let meter = QuotaWindow {
            remaining: percent / 100.0,
            // The local time zone abbreviation may be ambiguous. Keep the original text.
            resets_at: reset
                .trim()
                .strip_prefix("(resets ")
                .and_then(|s| s.strip_suffix(')'))
                .map(String::from),
        };
        match window {
            "Five Hour" => row.five_hour = Some(meter),
            "Weekly" => row.weekly = Some(meter),
            _ => {}
        }
    }
    rows.retain(|row| row.five_hour.is_some() || row.weekly.is_some());
    if rows.is_empty() {
        return Err("Antigravity 未上报可识别的周期额度".into());
    }
    Ok(rows)
}

#[uniffi::export]
impl Engine {
    pub fn account_quota(&self) -> Result<Vec<QuotaPool>, super::HistoryError> {
        let program = self.program.as_ref().map_err(Clone::clone)?;
        Ok(self.runtime.block_on(self.catalog.quota(program))?)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn grok_rejects_other_billing_periods_or_missing_credits() {
        let mut response = serde_json::json!({"config":{"creditUsagePercent":45,"currentPeriod":{"type":"USAGE_PERIOD_TYPE_MONTHLY"}}});
        assert!(parse_grok_quota(&response).is_err());
        response["config"]["currentPeriod"]["type"] = "USAGE_PERIOD_TYPE_WEEKLY".into();
        response["config"]["creditUsagePercent"] = Value::Null;
        assert!(parse_grok_quota(&response).is_err());
    }

    #[test]
    fn pi_session_deltas_exclude_old_turns_and_reject_inconsistent_reports() {
        let before = PiTokens::parse(
            "Messages: 2\nTokens: in 9, out 6, cache read 5, cache write 1, total 21",
        )
        .unwrap();
        let after =
            PiTokens::parse("Tokens: in 13, out 8, cache read 7, cache write 2, total 30").unwrap();
        let delta = after.since(&before).unwrap();
        assert_eq!(
            delta,
            serde_json::json!({"inputTokens":7,"cachedReadTokens":2,"outputTokens":2,"totalTokens":9})
        );
        assert_eq!(before.since(&after), None);
        assert_eq!(
            PiTokens::parse("Tokens: in 9, out 6, cache read 5, cache write 1, total 18"),
            None
        );
        assert_eq!(PiTokens::parse("Messages: 5"), None);
    }

    #[test]
    fn grok_uses_only_complete_prompt_ledger_or_standard_usage() {
        let mut result = serde_json::json!({"_meta":{"totalTokens":99,"inputTokens":2,"outputTokens":1,"usage":{"totalTokens":13,"reasoningTokens":4}}});
        let parse = |result: &Value| {
            TurnUsage::from_response(response_usage(crate::Provider::Grok, result), None, None)
        };
        assert_eq!(parse(&result).total, Some(13));
        assert_eq!(parse(&result).thought, Some(4));
        result["_meta"]["usage"]["usageIsIncomplete"] = true.into();
        assert_eq!(parse(&result).total, None);
        result["usage"] = serde_json::json!({"totalTokens":14});
        assert_eq!(parse(&result).total, Some(14));
    }

    #[test]
    fn quota_uses_durations_and_skips_unreported_or_unrelated_meters() {
        let rows = parse_quota(&json!({"pools":[
            {"poolId":"codex","meters":[
                {"meterId":"primary","window":"P7D","usedPercent":39,"resetsAt":"2026-10-06T18:00:00Z"},
                {"window":"PT5H","used":10,"size":100}
            ]},
            {"poolId":"credits","meters":[{"remaining":50}]},
            {"poolId":"other","label":"Other","meters":[
                {"window":"PT5H","usedPercent":55.1},{"window":"P7D","usedPercent":101}
            ]}
        ]})).unwrap();
        assert_eq!(rows.len(), 2);
        assert!(rows[0].five_hour.is_none());
        let weekly = rows[0].weekly.as_ref().unwrap();
        assert_eq!(weekly.remaining, 0.61);
        assert_eq!(weekly.resets_at.as_deref(), Some("2026-10-06T18:00:00Z"));
        assert_eq!(rows[1].five_hour.as_ref().unwrap().remaining, 0.449);
        assert_eq!(rows[1].weekly.as_ref().unwrap().remaining, 0.0);
        assert!(parse_quota(&json!({"pools":[]})).unwrap().is_empty());
        assert!(parse_quota(&json!({})).is_err());
    }

    #[test]
    fn agy_quota_separates_families_and_ignores_context_and_invalid_values() {
        let text = "### Session\n- Context: 123 / 123 (100%)\n### Quota\n- **Gemini Models**\n  - Weekly Limit Remaining: 65% (resets 2026-12-27 15:24 CST)\n  - Five Hour Limit Remaining: 44.9%\n- **Claude and GPT models**\n  - Weekly Limit Remaining: 0%\n  - Five Hour Limit Remaining: 101%\n### Other\n- Weekly Limit Remaining: 98%";
        let rows = parse_agy_quota(text).unwrap();
        assert_eq!(rows.len(), 2);
        assert_eq!(rows[0].id, "Gemini Models");
        assert_eq!(rows[0].five_hour.as_ref().unwrap().remaining, 0.449);
        let weekly = rows[0].weekly.as_ref().unwrap();
        assert_eq!(weekly.remaining, 0.65);
        assert_eq!(weekly.resets_at.as_deref(), Some("2026-12-27 15:24 CST"));
        assert_eq!(rows[1].weekly.as_ref().unwrap().remaining, 0.0);
        assert!(rows[1].five_hour.is_none());
        assert!(parse_agy_quota("### Session\n- Context: 123 / 123 (100%)").is_err());
    }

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
