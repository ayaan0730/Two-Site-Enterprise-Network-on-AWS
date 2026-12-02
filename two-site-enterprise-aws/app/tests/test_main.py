from fastapi.testclient import TestClient

from main import app

client = TestClient(app)


def test_health_returns_ok():
    response = client.get("/health")
    assert response.status_code == 200
    assert response.json()["status"] == "ok"


def test_list_employees_has_seed_data():
    response = client.get("/employees")
    assert response.status_code == 200
    assert len(response.json()) >= 2


def test_get_missing_employee_returns_404():
    response = client.get("/employees/9999")
    assert response.status_code == 404


def test_create_employee():
    payload = {"name": "Test User", "department": "IT", "office": "site-b"}
    response = client.post("/employees", json=payload)
    assert response.status_code == 201
    body = response.json()
    assert body["name"] == "Test User"
    assert client.get(f"/employees/{body['id']}").status_code == 200


def test_create_employee_rejects_unknown_office():
    payload = {"name": "Test User", "department": "IT", "office": "site-z"}
    assert client.post("/employees", json=payload).status_code == 422


def test_metrics_endpoint_exposes_request_counter():
    client.get("/health")
    response = client.get("/metrics")
    assert response.status_code == 200
    assert "http_requests_total" in response.text
