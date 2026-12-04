OMA Attenuation API (optical level measurements)
Measures the optical levels (tx/rx in dBm) of one port, at both site ends of the link.
A measurement is asynchronous: you request it, the API calls you back when it is
done, and then you fetch the results.

Base URL: {api_url}
Auth: pass "auth": "{auth}" to every http@1 call to this API. Never put credentials in a workflow.

1. Start a measurement
   POST {api_url}/optical_level_measurements
   Body:
   {"optical_level_measurement": {
     "access_device": "<device, e.g. ipd-504>",
     "access_interface": "<port, e.g. 2>",
     "callback_url": "<where the API calls you back>"}}
   Answers: {"optical_level_measurement_id": 17}
   A second measurement of the same device and port while one is running is refused (HTTP 400).

2. The callback
   When the measurement is done, the API POSTs to the callback_url you gave it.
   Use {callback_url}/<key> as callback_url and wait with callback@1 on the same key.
   The key must come from uuid@1, so every run waits for its own callback.
   The callback's params: {"optical_level_measurement_id": 17}
   It takes a few seconds. callback@1's "timeout" must be at most 60000.

3. Fetch the results
   GET {api_url}/optical_level_measurements/<id>
   Answers:
   {"optical_level_measurement": {
     "id": 17,
     "aasm_state": "finished",
     "options": {"access_device": "ipd-504", "access_interface": "2"},
     "optical_level_results": [
       {"site_end": "A", "device": "ipd-504", "port": "2", "sfp_type": "1000BASE-LX10",
        "tx": ["-6.12"], "rx": ["-10.68"], "tx_range_valid": true, "rx_range_valid": true,
        "status_message": "OK", "min_tx": -9.0, "max_tx": -3.0, "min_rx": -19.0, "max_rx": -3.0},
       {"site_end": "B", "device": "ipd-504-remote", ...}
     ]}}
   One result per site end. "tx" and "rx" are lists with one level each, as strings.
   status_message is "OK", "Tx level out of range", "Rx level out of range" or
   "Tx and Rx levels out of range".
