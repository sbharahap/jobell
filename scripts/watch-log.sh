#!/bin/bash
# Shows what the app is doing, live. Info-level entries are not written to disk, so `log show`
# after the fact finds nothing and only a live stream catches them.
exec /usr/bin/log stream --style compact --level info \
  --predicate 'subsystem == "com.sbharahap.JobFit" OR (process == "JobFit" AND messageType >= 16)'
