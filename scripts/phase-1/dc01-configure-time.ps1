#
# DC01 - Make the PDC emulator take its time from FW01 (OPNsense)
#
# Why commands: Windows has no GUI to choose the NTP source of a DC
# (only via GPO, Phase 1 step 7). Run in an elevated PowerShell on DC01.
#
# Lessons learned (2026-10-18):
#   - Real cause of the first failure: the commands were pasted all at once, so
#     /resync ran right after Restart-Service while the peer was still
#     "Pending" -> "no time data was available". Until it syncs, w32time falls
#     back to Local CMOS Clock and announces itself as Stratum 1 ("radio
#     clock") - dangerous with /reliable:yes, because every domain member would
#     trust an unsynchronised clock. Wait ~1 minute after the restart.
#   - ",0x8" (client mode, Mode 3) was added during troubleshooting. It may not
#     have been strictly needed, but it is the recommended setting for a
#     non-Windows NTP server like OPNsense's ntpd, so it stays.
#   - Hyper-V "Time synchronization" integration service is OFF for DC01,
#     otherwise the host clock would override this setting.
#

# 0. Optional check: does FW01 answer NTP at all?
w32tm /stripchart /computer:10.10.10.1 /samples:3 /dataonly

# 1. Configure FW01 as the only source, client mode, and announce DC01 as reliable
w32tm /config /manualpeerlist:"10.10.10.1,0x8" /syncfromflags:manual /reliable:yes /update
Restart-Service w32time

# 2. Wait for the peer to become Active, then sync
Start-Sleep -Seconds 60
w32tm /resync /rediscover

# 3. Verify: Source = 10.10.10.1,0x8 / Peer State = Active / Mode = 3 (Client)
w32tm /query /status
w32tm /query /peers
