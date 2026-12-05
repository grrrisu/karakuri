IPlan Work Order API (work orders of the field service), api: "iplan"
A work order says what the field service builds on a device: the device itself,
its cards, the SFPs on the cards and their ports, and the links.

Use the tools. Only the completion (3.) can also be done with http@1.

1. Find the work order of a device: iplan_work_order@1 with the hostname.
   It finds the one CREATE_FANO work order of that hostname that is inProgress, and
   fails the step when there is none or more than one.
   Output:
   - work_order: the whole work order, a large object. Don't read it with json@1;
     pass it to tmf_reader@1.
   - id, e.g. "WO-ipd-mus999-olt-fh-01", and state, always "inProgress"
   - requested_start_date and requested_completion_date: when the work may be done,
     ISO 8601 with offset, e.g. "2026-12-05T09:12:40.123Z". Check them with
     date_window@1.

2. Read from the work order: tmf_reader@1 with the work_order and a property.
   "port": the first port of the work order that has a value, e.g. "1.1.1". This is
   the port to measure on the device with the work order's hostname.

3. Set the work order to completed: iplan_complete_work_order@1 with the work order's
   id from iplan_work_order@1. Only an inProgress work order can be completed; any
   other fails the step (HTTP 409).
   The same with http@1 and "api": "iplan":
   PATCH path /tmf-api/workOrderManagement/v5/workOrder/<id>
   (build it with template@1 and "encoding": "url"), body {"state": "completed"}.
   Answers with the work order, its "state" now "completed".
