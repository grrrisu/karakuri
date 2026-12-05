WLA (ZTD predeployment of devices), api: "wla"
ZTD (zero touch deployment) prepares a new device so that it configures itself when
it is switched on. The predeployment is started per hostname.

Use wla_ztd_start@1 with the hostname and the ESN: it does the call below in one step.

The call, with http@1 and "api": "wla" plus a "path". The base URL and the credentials
come from config; never put a URL or credentials of this API in a workflow.
   POST path /cip-routes/provisioning/ztd/<hostname>/start
   Build the path with template@1 and "encoding": "url".
   Body, a JSON object:
   {"sourceSystem": "access-pfm", "resourceItems": [{"resourceSerialNumber": "<esn>"}]}
   Synchronous, there is no callback. Answers:
   {"hostname": "ipd-mus999-olt-fh-01", "status": "started", "sourceSystem": "access-pfm",
    "resourceSerialNumbers": ["ESN-POC-0001"], "startedAt": "2026-12-05T10:00:00.000Z"}
   A predeployment already running for the hostname is refused (HTTP 409).

The ESN is the device's serial number. For the PoC any value works: put a literal
such as "ESN-POC-0001" into the workflow.
