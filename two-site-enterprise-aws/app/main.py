"""Employee Directory API - an internal service that runs in Site A.

Site B reaches it only through the WireGuard tunnel, which proves the
site-to-site VPN works. It also exposes Prometheus metrics at /metrics.
"""

import time
from threading import Lock

from fastapi import FastAPI, HTTPException, Request, Response
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest
from pydantic import BaseModel, Field

app = FastAPI(title="Employee Directory API", version="1.0.0")

REQUESTS = Counter(
    "http_requests_total", "Total HTTP requests", ["method", "path", "status"]
)
LATENCY = Histogram(
    "http_request_duration_seconds", "HTTP request latency in seconds", ["method", "path"]
)


class EmployeeIn(BaseModel):
    name: str = Field(min_length=1, max_length=100)
    department: str = Field(min_length=1, max_length=50)
    office: str = Field(pattern="^(site-a|site-b)$")


class Employee(EmployeeIn):
    id: int


_db: dict[int, Employee] = {
    1: Employee(id=1, name="Asha Verma", department="Network Operations", office="site-a"),
    2: Employee(id=2, name="Rohan Mehta", department="Security", office="site-b"),
}
_next_id = 3
_lock = Lock()


@app.middleware("http")
async def record_metrics(request: Request, call_next):
    start = time.perf_counter()
    response = await call_next(request)
    route = request.scope.get("route")
    path = route.path if route is not None else "unmatched"  # avoid one label per URL
    LATENCY.labels(request.method, path).observe(time.perf_counter() - start)
    REQUESTS.labels(request.method, path, str(response.status_code)).inc()
    return response


@app.get("/health")
def health() -> dict:
    return {"status": "ok", "service": "employee-directory", "site": "site-a"}


@app.get("/employees", response_model=list[Employee])
def list_employees() -> list[Employee]:
    return list(_db.values())


@app.get("/employees/{employee_id}", response_model=Employee)
def get_employee(employee_id: int) -> Employee:
    employee = _db.get(employee_id)
    if employee is None:
        raise HTTPException(status_code=404, detail="Employee not found")
    return employee


@app.post("/employees", response_model=Employee, status_code=201)
def create_employee(data: EmployeeIn) -> Employee:
    global _next_id
    with _lock:
        employee = Employee(id=_next_id, **data.model_dump())
        _db[employee.id] = employee
        _next_id += 1
    return employee


@app.get("/metrics", include_in_schema=False)
def metrics() -> Response:
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)
