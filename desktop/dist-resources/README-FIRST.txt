SKY ROYAL DESKTOP - QUICK START GUIDE
=====================================

Follow these 8 steps (no Java, Maven, or Git required):

1. Install PostgreSQL 18 on Windows (https://www.postgresql.org/download/windows/).
   During setup, keep user "postgres", port 5432, and enter the password David gives you separately.

2. Unzip this SkyRoyal-Desktop folder anywhere on your PC (for example Desktop or Documents).

3. Open the config\ folder, copy skyroyal.local.properties.example to skyroyal.local.properties,
   and replace CHANGE_ME with the PostgreSQL password David gave you.

4. Double-click Setup-Database.cmd once to create and populate the flight_reservation database.

5. Double-click Reseed.cmd the night before presenting to refresh the rolling 14-day flight schedule.

6. Double-click SkyRoyal.exe to launch the Sky Royal desktop application.

7. Test logins:
   - Customer: customer  / Passw0rd!
   - Admin:    testadmin / Passw0rd!

8. Simulated test payment card (no real money moves):
   - Approve:  4242 4242 4242 4242 (any future expiry + any 3-digit CVV)


TROUBLESHOOTING
---------------

- Windows SmartScreen ("Windows protected your PC"):
  SkyRoyal.exe is unsigned. Click "More info", then click "Run anyway".

- PostgreSQL service not running:
  Press Win+R, type services.msc, find "postgresql-x64-18", right-click and click "Start".

- Wrong password:
  Check db.password in config\skyroyal.local.properties (no extra spaces) and make sure it
  matches the password you set when installing PostgreSQL 18.

- Low memory / slow laptop:
  Close Microsoft Edge and other heavy programs before launching SkyRoyal.exe.

- Application log files:
  Logs are written to: %LOCALAPPDATA%\SkyRoyal\logs
