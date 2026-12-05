OMA Attenuation API (optical level measurements), api: "oma"
Measures the optical levels (tx/rx in dBm) of one port, at both site ends of the link.
A measurement is asynchronous: you request it, the API calls you back when it is
done, and then you fetch the results.

Call it with http@1 and "api": "oma" plus a "path". The base URL and the credentials
come from config; never put a URL or credentials of this API in a workflow.

1. Start a measurement
   POST path /optical_level_measurements
   Body:
   {"optical_level_measurement": {
     "access_device": "<device, e.g. ipd-504>",
     "access_interface": "<port, e.g. 2>",
     "callback_url": "<where the API calls you back>"}}
   Answers: {"optical_level_measurement_id": 17}
   A second measurement of the same device and port while one is running is refused (HTTP 400).

2. The callback
   When the measurement is done, the API POSTs to the callback_url you gave it.
   Get the URL and its key from callback_url@1: pass its "url" as callback_url and
   wait with callback@1 on its "key".
   The callback's params: {"optical_level_measurement_id": 17}
   It takes a few seconds. callback@1's "timeout" must be at most 60000.

3. Fetch the results
   GET path /optical_level_measurements/<id>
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
