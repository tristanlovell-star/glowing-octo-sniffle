#!/usr/bin/env python3
"""Prints what the Spend Pace widget would show, straight from PocketSmith.

A dependency-free Python mirror of the Swift budget engine (Core/BudgetEngine.swift),
for checking the numbers without building the app.

    export POCKETSMITH_KEY=your-developer-key
    python3 Tools/spend_check.py --target 15000
    python3 Tools/spend_check.py --pay-match "Salary from" --pay-day 15 --amounts

Without --target, the pay that landed this month is used as the 100% target.
Without --amounts only percentages are printed, like the widget.
"""
import argparse
import calendar
import datetime as dt
import json
import os
import re
import sys
import urllib.parse
import urllib.request

BASE = "https://api.pocketsmith.com/v2"
DEFAULT_ACCOUNT_TYPES = {"bank", "credits", "cash"}
TOLERANCE = 7          # days either side of the nominal pay day that pay may land
PAIRING_DAYS = 4       # an unflagged transfer is matched to its other half within this many days


# ---- PocketSmith API -------------------------------------------------------

def get_all(key, path, **query):
    query["per_page"] = 100
    url = f"{BASE}/{path}?{urllib.parse.urlencode(sorted(query.items()))}"
    results = []
    while url:
        request = urllib.request.Request(url, headers={"X-Developer-Key": key, "Accept": "application/json"})
        with urllib.request.urlopen(request, timeout=30) as response:
            body = json.load(response)
            link = response.headers.get("Link", "")
        if isinstance(body, dict):
            return body
        results += body
        match = re.search(r'<([^>]+)>;\s*rel="next"', link)
        url = match.group(1) if match else None
    return results


# ---- Pay period ------------------------------------------------------------

def day(text):
    return dt.date.fromisoformat(text[:10])


def clamped(year, month, day_of_month):
    index = year * 12 + (month - 1)
    year, month = index // 12, index % 12 + 1
    return dt.date(year, month, min(max(day_of_month, 1), calendar.monthrange(year, month)[1]))


def nominal_on_or_before(today, dom):
    this_month = clamped(today.year, today.month, dom)
    return this_month if this_month <= today else clamped(today.year, today.month - 1, dom)


def nominal_after(d, dom):
    this_month = clamped(d.year, d.month, dom)
    return this_month if this_month > d else clamped(d.year, d.month + 1, dom)


def value(item):
    amount = item.get("amount_in_base_currency")
    return item["amount"] if amount is None else amount


def flagged_transfer(t):
    return bool(t.get("is_transfer")) or bool((t.get("category") or {}).get("is_transfer"))


def is_income(category):
    return (category or {}).get("refund_behaviour") == "debits_are_deductions"


def is_pay(t, settings):
    if value(t) < max(settings["pay_minimum"], 0.01) or flagged_transfer(t):
        return False
    if settings.get("pay_account") and t["transaction_account"]["id"] != settings["pay_account"]:
        return False
    match = settings.get("pay_match", "").strip().lower()
    if not match:
        return is_income(t.get("category"))
    return match in (t.get("payee") or "").lower()


def pay_period(today, settings, transactions):
    dom = settings["pay_day"]
    nominal_start = nominal_on_or_before(today, dom)
    nominal_next = nominal_after(nominal_start, dom)
    earliest = nominal_start - dt.timedelta(days=TOLERANCE)
    pays = []
    for t in transactions:
        d = day(t["date"])
        if not is_pay(t, settings) or not (earliest <= d <= today):
            continue
        if d <= nominal_start + dt.timedelta(days=TOLERANCE) or d >= nominal_next - dt.timedelta(days=TOLERANCE):
            pays.append((d, value(t)))
    pay = max(pays) if pays else None
    start = pay[0] if pay else nominal_start
    end = nominal_after(start + dt.timedelta(days=2 * TOLERANCE), dom)
    return start, end, (pay[1] if pay else None)


# ---- Budget ----------------------------------------------------------------

def compute(settings, period, transactions, events, categories, accounts, today):
    start, end, pay_amount = period

    included = settings.get("accounts")
    if included is None:
        included = {a["id"] for a in accounts if a.get("type") in DEFAULT_ACCOUNT_TYPES}
    included = set(included)
    count_all = not accounts and settings.get("accounts") is None
    included_parents = {a.get("account_id") for a in accounts if a["id"] in included}

    parent_of = {}

    def walk(nodes, parent):
        for node in nodes:
            if parent is not None:
                parent_of[node["id"]] = parent
            walk(node.get("children") or [], node["id"])

    walk(categories, None)

    def lineage(category):
        if not category:
            return []
        chain = [category["id"]]
        nxt = parent_of.get(category["id"], category.get("parent_id"))
        while nxt is not None and nxt not in chain:
            chain.append(nxt)
            nxt = parent_of.get(nxt)
        return chain

    excluded = set(settings.get("excluded_categories") or [])

    def is_excluded(category):
        return bool(excluded) and any(c in excluded for c in lineage(category))

    def cents(amount):
        return round(amount * 100)

    flagged = {}
    for t in transactions:
        if flagged_transfer(t):
            flagged.setdefault(cents(value(t)), []).append(t)

    def is_transfer(t):
        if flagged_transfer(t):
            return True
        if t.get("category"):
            return False
        return any(
            other["transaction_account"]["id"] != t["transaction_account"]["id"]
            and abs((day(other["date"]) - day(t["date"])).days) <= PAIRING_DAYS
            for other in flagged.get(-cents(value(t)), [])
        )

    def spend(t):
        category = t.get("category")
        if is_transfer(t) or is_income(category):
            return None
        if value(t) < 0:
            return -value(t)
        return -value(t) if (category or {}).get("refund_behaviour") == "credits_are_refunds" else None

    bills = {}
    for e in events:
        category, d = e.get("category"), day(e["date"])
        if not category or not (start <= d < end):
            continue
        if value(e) >= 0 or e.get("is_transfer") or category.get("is_transfer"):
            continue
        if not category.get("is_bill") or is_income(category) or is_excluded(category):
            continue
        parent = (e.get("scenario") or {}).get("account_id")
        if parent is not None and not count_all and parent not in included_parents:
            continue
        bill = bills.setdefault(category["id"], dict(title=category["title"], forecast=0.0, past=0.0, future=0.0, next_due=None, paid=0.0))
        bill["forecast"] += -value(e)
        if d > today:
            bill["future"] += -value(e)
            bill["next_due"] = min(bill["next_due"] or d, d)
        else:
            bill["past"] += -value(e)

    spent = pending_total = 0.0
    pending_count = 0
    by_category = {}
    lines = []
    for t in transactions:
        d = day(t["date"])
        if not (start <= d < end):
            continue
        if not count_all and t["transaction_account"]["id"] not in included:
            continue
        if is_excluded(t.get("category")):
            continue
        amount = spend(t)
        if amount is None:
            continue
        spent += amount
        if t.get("status") == "pending":
            pending_total += amount
            pending_count += 1
        bill_id = next((c for c in lineage(t.get("category")) if c in bills), None)
        if bill_id is not None:
            bills[bill_id]["paid"] += amount
        title = (t.get("category") or {}).get("title", "Uncategorised")
        by_category[title] = by_category.get(title, 0.0) + amount
        lines.append((d, t.get("payee"), amount, t.get("status") == "pending", title))

    for bill in bills.values():
        paid = max(0.0, bill["paid"])
        owed = bill["future"] + (0.0 if paid > 0.005 else bill["past"])
        bill["remaining"] = min(max(0.0, bill["forecast"] - paid), owed)

    target = pay_amount if settings.get("target") is None and pay_amount else (settings.get("target") or 0.0)
    bills_forecast = sum(b["forecast"] for b in bills.values())
    bills_remaining = sum(b["remaining"] for b in bills.values())
    return dict(
        start=start, end=end, pay_amount=pay_amount, target=target, spent=spent,
        bills_forecast=bills_forecast, bills_remaining=bills_remaining,
        available=target - spent - bills_remaining, discretionary=target - bills_forecast,
        pending_total=pending_total, pending_count=pending_count,
        bills=sorted(bills.values(), key=lambda b: (-b["remaining"], -b["forecast"])),
        categories=sorted(by_category.items(), key=lambda kv: -kv[1]), lines=sorted(lines, key=lambda l: l[0], reverse=True),
    )


def report(result, today, show_amounts=False, elapsed=None):
    target = result["target"]
    if target <= 0:
        return "No target: pass --target, or --pay-match so this month's pay can be found."
    days = max(1, (result["end"] - today).days)
    length = max(1, (result["end"] - result["start"]).days)
    if elapsed is None:
        elapsed = min(1.0, max(0.0, ((today - result["start"]).days + 0.5) / length))
    ideal = result["discretionary"] * (1 - elapsed)
    pace = (result["available"] - ideal) / target

    def show(amount):
        text = f"{amount / target:7.1%}"
        return f"{text}   ${amount:>11,.2f}" if show_amounts else text

    out = [
        f"Pay period {result['start']:%d %b} to {result['end'] - dt.timedelta(days=1):%d %b}"
        f"  ({'pay found' if result['pay_amount'] else 'no pay found: using the nominal pay day'})",
        f"  Target               {show(target)}",
        f"  Spent so far         {show(result['spent'])}   ({result['pending_count']} pending: {show(result['pending_total']).strip()})",
        f"  Bills still to come  {show(result['bills_remaining'])}   (of {show(result['bills_forecast']).strip()} forecast)",
        f"  LEFT TO SPEND        {show(result['available'])}",
        f"  {days} days left: {show(max(0, result['available']) / days).strip()} a day",
        f"  Pace: {'over budget' if result['available'] < 0 else f'{abs(pace):.0%} ' + ('ahead of' if pace >= 0 else 'behind') + ' pace'}",
        "", "Bills this pay period:",
    ]
    for bill in result["bills"]:
        due = f"next {bill['next_due']:%d %b}" if bill["next_due"] else "date passed"
        out.append(f"  {bill['title'][:34]:34} forecast {show(bill['forecast'])}  paid {show(bill['paid'])}  held {show(bill['remaining'])}  {due}")
    out += ["", "Where it has gone:"]
    out += [f"  {title[:34]:34} {show(amount)}" for title, amount in result["categories"][:12]]
    return "\n".join(out)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--target", type=float, help="monthly spend target (default: this month's actual pay)")
    parser.add_argument("--pay-day", type=int, default=15, help="day of the month pay is due (default 15)")
    parser.add_argument("--pay-match", default="", help="text in the pay transaction's payee (default: any income over --pay-minimum)")
    parser.add_argument("--pay-minimum", type=float, default=1000)
    parser.add_argument("--amounts", action="store_true", help="show dollar amounts as well as percentages")
    args = parser.parse_args()

    key = os.environ.get("POCKETSMITH_KEY")
    if not key:
        sys.exit("Set POCKETSMITH_KEY to a PocketSmith developer key (Settings > Security & connections > Manage developer keys).")
    settings = dict(target=args.target, pay_day=args.pay_day, pay_match=args.pay_match, pay_minimum=args.pay_minimum)

    today = dt.date.today()
    user = get_all(key, "me")["id"]
    search_start = nominal_on_or_before(today, args.pay_day) - dt.timedelta(days=TOLERANCE)
    transactions = get_all(key, f"users/{user}/transactions", start_date=search_start.isoformat(), end_date=today.isoformat())
    period = pay_period(today, settings, transactions)
    events = get_all(key, f"users/{user}/events", start_date=period[0].isoformat(), end_date=(period[1] - dt.timedelta(days=1)).isoformat())
    categories = get_all(key, f"users/{user}/categories")
    accounts = get_all(key, f"users/{user}/transaction_accounts")
    print(report(compute(settings, period, transactions, events, categories, accounts, today), today, args.amounts))


if __name__ == "__main__":
    main()
