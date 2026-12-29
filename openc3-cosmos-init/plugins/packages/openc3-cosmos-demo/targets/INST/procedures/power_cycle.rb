# Turns a power supply channel and a light off and on again. It works with every
# target which implements these ontologies. Script Runner asks which ones to use. To
# choose them when starting the script instead, set environment variables such as
# ROLE_BUS to INST CH1 and ROLE_LIGHT to INST.
ontology_role("POWER_SUPPLY", 1, name: "BUS")
ontology_role("LIGHT", 1)

cmd("$BUS OFF")
cmd("$LIGHT OFF")
wait_check("$BUS STATUS MEAS_VOLTAGE < 0.5", 10)
wait_check("$LIGHT STATUS STATE == 'OFF'", 10)

cmd("$BUS ON")
cmd("$LIGHT ON")
wait_check("$BUS STATUS OUTPUT == 'ON'", 10)
wait_check("$LIGHT STATUS STATE == 'ON'", 10)
