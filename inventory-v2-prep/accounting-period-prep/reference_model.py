"""Small executable contract model; not an inventory engine or database migration.

Opening corrections use a verified historical cost, not January's live average.
Later events replay in stable recorded order, on a revised opening. No floating
point, no production credentials or access, no mutation of input events.
"""
from dataclasses import dataclass
from datetime import date, timedelta
from decimal import Decimal, ROUND_HALF_UP

D = Decimal
SIX = D("0.000001")


def money(value):
    return D(value).quantize(SIX, rounding=ROUND_HALF_UP)


@dataclass(frozen=True)
class Balance:
    qty: Decimal
    value: Decimal

    def __post_init__(self):
        if self.qty < 0 or self.value < 0 or (self.qty == 0 and self.value != 0):
            raise ValueError("Invalid inventory balance")

    def receive(self, qty, cost):
        if qty <= 0 or cost < 0:
            raise ValueError("Invalid receipt")
        return Balance(self.qty + qty, money(self.value + cost))

    def issue(self, qty, historical_value=None):
        if qty <= 0 or qty > self.qty:
            raise ValueError("Insufficient stock")
        value = money(self.value * qty / self.qty) if historical_value is None else money(historical_value)
        if value < 0 or value > self.value or (qty == self.qty and value != self.value):
            raise ValueError("Invalid carrying value")
        return Balance(self.qty - qty, money(self.value - value)), value


@dataclass(frozen=True)
class Event:
    event_id: str
    day: date
    kind: str
    qty: Decimal
    value: Decimal | None = None
    original: str | None = None


def deduplicate(events):
    by_id = {}
    for event in events:
        if not event.event_id or event.qty <= 0:
            raise ValueError("Invalid event")
        if event.event_id in by_id and by_id[event.event_id] != event:
            raise ValueError("Conflicting request ID")
        by_id[event.event_id] = event
    return list(by_id.values())


def revised_opening(original, boundary, corrections):
    """Only already-validated pre-cutover changes; each sale has historical basis."""
    balance = original
    cogs = {}
    for e in deduplicate(corrections):
        if e.day >= boundary or e.value is None:
            raise ValueError("Verified historical date and value required")
        if e.kind == "sale":
            balance, cost = balance.issue(e.qty, e.value)
            cogs[e.event_id] = cost
        elif e.kind in {"receipt", "return"}:
            balance = balance.receive(e.qty, e.value)
            if e.kind == "return":
                cogs[e.event_id] = -e.value
        else:
            raise ValueError("Unsupported historical event")
    return balance, cogs


def replay(opening, boundary, events, legacy_basis=None):
    """One-SKU example, ordered by business date + stable input tie order.

    Actual V2 must specify chronology across its full event/obligation graph.
    This example returns derived values, never modifies original input events.
    """
    balance = opening
    basis = dict(legacy_basis or {})
    returned = {}
    cogs = {}
    openings = {boundary: balance}
    month = boundary
    for e in sorted(deduplicate(events), key=lambda e: e.day):
        if e.day < boundary:
            raise ValueError("Historical activity needs opening reconciliation")
        target_month = e.day.replace(day=1)
        while month < target_month:
            month = (month.replace(day=28) + timedelta(days=4)).replace(day=1)
            openings[month] = balance
        if e.kind == "receipt" and e.value is not None:
            balance = balance.receive(e.qty, e.value)
        elif e.kind == "sale" and e.value is None:
            balance, cost = balance.issue(e.qty)
            basis[e.event_id] = (e.qty, cost)
            cogs[e.event_id] = cost
        elif e.kind == "return":
            if e.original not in basis:
                raise ValueError("Missing original sale basis")
            q, v = basis[e.original]
            prevq, prevv = returned.get(e.original, (D(0), D(0)))
            if prevq + e.qty > q:
                raise ValueError("Return exceeds original quantity")
            cumv = money(v * (prevq + e.qty) / q)
            cost = cumv - prevv
            returned[e.original] = (prevq + e.qty, cumv)
            balance = balance.receive(e.qty, cost)
            cogs[e.event_id] = -cost
        elif e.kind == "transfer" and e.value is None:
            if e.qty > balance.qty:
                raise ValueError("Insufficient total balance")
            # Scope/lot proof must be handled separately in real deployment.
        else:
            raise ValueError("Unsupported event")
    return balance, openings, cogs


class PeriodPolicy:
    """Reference close boundary; reconciliation proof is external to this model."""
    def __init__(self, first_month):
        if first_month.day != 1:
            raise ValueError("Month start required")
        self.closed_through = first_month - timedelta(days=1)
        self.audit = []

    def assert_open(self, day):
        if day <= self.closed_through:
            raise ValueError("Accounting period closed")

    def close(self, month, today, *, admin, verified):
        end = (month.replace(day=28) + timedelta(days=4)).replace(day=1) - timedelta(days=1)
        if not admin or not verified or month.day != 1 or month != self.closed_through + timedelta(days=1) or end >= today:
            raise ValueError("Sequential, verified, completed month and admin required")
        self.audit.append(("close", self.closed_through, end))
        self.closed_through = end

    def reopen(self, month, *, admin, reason):
        if not admin or not reason.strip() or month.day != 1 or month > self.closed_through:
            raise ValueError("Admin and reason required for closed month")
        before = self.closed_through
        self.closed_through = month - timedelta(days=1)
        self.audit.append(("reopen", before, self.closed_through, reason))
