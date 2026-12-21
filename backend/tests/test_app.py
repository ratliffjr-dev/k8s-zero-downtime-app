import pytest

from app import app


@pytest.fixture
def client(monkeypatch):
    monkeypatch.setenv("API_KEY", "test-key")
    app.config["TESTING"] = True
    return app.test_client()


def test_info_returns_hostname_and_counter(client):
    data = client.get("/api/info").get_json()
    assert data["hostname"]
    assert isinstance(data["counter"], int)


def test_counter_increments(client):
    first = client.get("/api/info").get_json()["counter"]
    second = client.get("/api/info").get_json()["counter"]
    assert second == first + 1


def test_api_key_is_never_exposed(client):
    body = client.get("/api/info").get_data(as_text=True)
    assert "test-key" not in body
    assert client.get("/api/info").get_json()["api_key_configured"] is True


def test_healthz(client):
    assert client.get("/healthz").status_code == 200


def test_readyz_ready_with_key(client):
    assert client.get("/readyz").status_code == 200


def test_readyz_not_ready_without_key(client, monkeypatch):
    monkeypatch.delenv("API_KEY")
    assert client.get("/readyz").status_code == 503
