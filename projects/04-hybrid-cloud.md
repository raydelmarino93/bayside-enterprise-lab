# Phase 4 — Hybrid Cloud (Azure)

> **Status:** 🟨 In progress — step 0 done (2026-10-22): an own Microsoft Entra tenant for Bayside, MFA for every account, a cloud-only emergency access account and a budget on the Azure credit. Step 1 done (2026-10-26): the on-premises users synchronized to Entra ID with **Microsoft Entra Cloud Sync** — custom domain `bayside.raydelmarino.com`, privileged accounts kept out of scope, password hash sync, a least-privilege sync administrator and the agent on the domain controller. Next: Azure Arc for the lab servers, then Microsoft Sentinel.
>
> **Evidence:** screenshots are published in [`img/phase-4/`](img/phase-4/) after redaction (emails, tenant and subscription IDs, the tenant's `onmicrosoft.com` domain, the home public IP, session/trace IDs and the university's tenant name covered with solid black boxes). `bayside.raydelmarino.com` is a public lab domain and is shown as is. Text evidence lives in [`evidence/phase-4/`](evidence/phase-4/). The repository is scanned with gitleaks before every push.

---

## 1. Goal

Connect *Bayside Logistics* to Microsoft Azure as a hybrid company:

- A Microsoft Entra tenant that the company (me) fully controls, protected before anything is synced into it.
- Users from the on-premises Active Directory (`corp.bayside.internal`) synchronized to Entra ID.
- The lab servers managed from Azure (Azure Arc), and later their logs in Microsoft Sentinel.
- All of it on a student budget: $100 of Azure credit that expires on 2027-01-09.

## 2. Architecture (identity and billing, after step 1)

```
Own tenant "Bayside Logistics Lab" (Microsoft Entra ID Free, US datacenters)
  ├── Verified custom domain: bayside.raydelmarino.com (TXT record on Cloudflare)
  ├── Cloud-only accounts
  │     ├── Owner: personal Microsoft account ── Global Administrator, two-step verification
  │     ├── breakglass01                     ── Global Administrator, MFA, emergency use only
  │     ├── adm.cloudsync                    ── Hybrid Identity Administrator only, MFA
  │     └── School account (B2B guest)       ── no roles; needed to move the subscription later
  ├── Synced from AD (source of authority = AD): ana.torres, luis.mendez, carla.reyes, sofia.navarro
  └── Security defaults: enabled (MFA for everyone)
            ▲
            │ HTTPS 443 outbound only (no inbound port opened)
            │
DC01 ── Microsoft Entra provisioning agent (runs as gMSA provAgentgMSA$)
  corp.bayside.internal, alternative UPN suffix bayside.raydelmarino.com
  ├── Bayside/Users (IT, Operations, Finance) ── IN scope (OU filter)
  ├── Bayside/Admin Accounts (adm.ana.torres)  ── out of scope
  └── Bayside/Service Accounts, computers, groups, built-in accounts ── out of scope

University tenant (students can't open the Entra admin pages)
  └── Azure for Students subscription ── $100 credit, expires 2027-01-09
        └── Budget $100 with alerts at 10 / 25 / 50 / 90 % actual + 100 % forecast
```

## 3. Key design decisions

| Decision | Why |
|---|---|
| **An own tenant, not the university's** | The Azure for Students subscription was created inside the university's tenant, where a student is *Owner* of the subscription but has no directory role at all. Directory sync needs a Global Administrator or Hybrid Identity Administrator in the tenant — something no university hands to a student — and a company's identity should live in a tenant the company controls. |
| **The tenant came from an Azure free account on a personal Microsoft account** | Creating a new workforce tenant from *Manage tenants* now requires a paying customer (Microsoft restricted it in late 2023 to stop abuse), and the personal account had no tenant of its own. Signing up for the Azure free account creates one, with the account as Global Administrator. The free trial's own subscription is not used: no resources, never upgraded; it disables itself after 30 days and the tenant stays. |
| **The Azure credit stays on Azure for Students; moving the subscription is decided before the first paid resource** | *Change directory* is supported for Azure for Students (only *Azure for Students Starter* is excluded) and needs the same user in both tenants — so the school account was invited into the Bayside tenant as a guest. The class does not use this credit, so it is all for the lab. Directory sync doesn't need a subscription at all, so the move is decided right before Azure Arc. One open question: I found no Microsoft documentation on whether the move affects the yearly Azure for Students renewal (the move itself does not change billing ownership). |
| **Security defaults, not Conditional Access** | Conditional Access needs Entra ID P1; the tenant is on the free tier. Security defaults are free and require MFA for every user, block legacy authentication and protect admin roles. They also apply to synced users: Ana's first cloud sign-in required MFA registration, with no option to skip. |
| **A cloud-only emergency access account (`breakglass01`)** | The only Global Administrator was a personal Microsoft account: losing it would mean losing the tenant. Microsoft recommends cloud-only emergency accounts that don't depend on any other identity. It has MFA (Microsoft Authenticator) and is not used for daily work. A second one may follow (Microsoft recommends two). |
| **Random 24-character passwords for cloud admin accounts, plus an offline copy of the emergency one** | Nobody types these passwords day to day, so they are random strings from the password manager rather than passphrases (same rule as Phase 1's service account). The password manager is self-hosted on the home NAS, so a paper copy of the emergency account is kept at home in case the NAS is down on the day it's needed. |
| **A subdomain of my own domain, not the root and not `onmicrosoft.com`** | `corp.bayside.internal` can't be verified in Entra (`.internal` is not routable on the internet), so users need a routable UPN suffix. The tenant's `*.onmicrosoft.com` name contains my personal email address and would have to be redacted in every screenshot. I own `raydelmarino.com`; only the subdomain `bayside.raydelmarino.com` was added and verified (one TXT record on Cloudflare). The root domain hosts an unrelated project, and a domain can be verified in only one tenant, so the root stays free. |
| **Alternative UPN suffix in AD, the AD domain name unchanged** | The standard fix for a non-routable AD domain: `bayside.raydelmarino.com` added under *AD Domains and Trusts → UPN Suffixes* and set on the four synced users. Their pre-Windows 2000 logon (`BAYSIDE\ana.torres`) doesn't change, so logons on WS01 and LNX01 are unaffected; only signing in with `@corp.bayside.internal` stops working. |
| **Admin accounts in their own OU, never synced** | `adm.ana.torres` (Domain Admin) lived in the same OU as the department users, so an OU-based sync scope would have copied it to the cloud. Microsoft recommends not synchronizing privileged accounts: a compromised cloud account must not hold the keys to AD, and the other way round. New OU `Bayside/Admin Accounts` (protected from deletion), outside the sync scope. Side effect, intended: the drive-map GPO (linked to `Bayside/Users`) no longer applies to the admin account. First step of the tiering planned for Phase 3. |
| **Microsoft Entra Cloud Sync, not Entra Connect Sync** | Cloud Sync is a lightweight agent configured from the portal (no local database or sync engine to maintain), several agents can be installed for high availability, and Microsoft recommends it for new deployments like this one. Everything this lab needs (users, password hash sync, OU scoping) is supported. |
| **The agent on DC01** | Microsoft supports the agent on a domain controller and asks to treat the agent server as **Tier 0**: whoever controls it controls which identities exist in the cloud. DC01 is already Tier 0. Installing it on FS01 would have turned the file server — the ransomware target of the Phase 3 attack campaign — into a Tier 0 asset. |
| **A group managed service account for the agent** | The wizard created `provAgentgMSA$`: its password is generated and rotated by AD and nobody knows it. The Domain Admin credentials were used only to create it; the agent never runs with a personal account. |
| **A dedicated, least-privilege sync administrator (`adm.cloudsync`)** | The installer needs an Entra account with at least *Hybrid Identity Administrator*, and Cloud Sync doesn't accept guest users. Using the owner account or `breakglass01` would mean Global Administrator for a job that needs one role; `adm.cloudsync` has only that role, follows the `adm.` naming of the AD admin accounts, and uses the custom domain. |
| **Scope = one OU, the default "All users and groups" rejected** | The new configuration starts with *All users and groups*, which would have synced every account in the forest, including `adm.ana.torres`, `svc-dhcp-dns` and the built-in accounts. The scope is the OU `Bayside/Users` (with its department sub-OUs) only. Groups are not synced yet. |
| **Password hash sync** | Users keep one password for the domain and the cloud, and cloud sign-in keeps working if the lab is off (it is shut down every night). What is sent is a hash of the password hash, never the password. Pass-through authentication or federation would make every cloud sign-in depend on servers that are off most of the day. |
| **Accidental-deletion protection with a threshold of 2** | If a sync cycle tries to delete more than two users at once (for example after a mistake in the OU or the filter), it stops and an email is sent. With four synced users, two is a meaningful limit. |
| **One-way sync: nothing written back to AD** | Password writeback and group provisioning to AD both need Entra ID P1, and leaving them off also means a compromised tenant has no path into the domain through the sync. Device sync is off as well (device identity is a separate topic). |
| **IE Enhanced Security Configuration off only during the install** | The agent's sign-in window is blocked by IE ESC, which stays on for DC01 (Phase 1, problem 27). It was turned off for Administrators, the agent was downloaded from the Entra admin center only, and IE ESC was turned back on right after. A checkpoint `DC01 - Before Cloud Sync` was taken first and deleted once the sync was verified. |
| **IdFix not run** | Microsoft's IdFix checks AD objects for sync problems before a large first sync. Here there were four hand-made users, the lab has no route to download tools into it, and Cloud Sync's provisioning logs show any per-object error anyway. |
| **Tenant display name `Bayside Logistics Lab`, data in US datacenters** | The display name is what shows in every screenshot and can be changed any time. The initial `*.onmicrosoft.com` domain was derived from the personal account and can't be renamed — one more reason for the custom domain. |
| **Weak MFA methods left off** | The tenant's authentication methods policy already allows passkeys, Microsoft Authenticator, software OATH tokens, Temporary Access Pass and email one-time passcodes (for guests), with SMS and voice calls off. It was reviewed and left as is. |

## 4. Steps completed

### 4.1 Step 0 — tenant, MFA and cost guardrails (2026-10-22)
1. **Where the subscription lives:** *Subscriptions → Azure for Students* showed the university's tenant as *Directory*, my role as **Owner**, status *Active*.
2. **No directory access there:** *Microsoft Entra ID → Overview* in the Azure portal and the Microsoft Entra admin center both answered **401 — You don't have access** (problem 1).
3. **No tenant on the personal account either:** signing in with my personal Microsoft account landed in Microsoft's shared *Microsoft Services* tenant, with the role *User* (problem 2).
4. **Azure free account** with the personal account (personal use, United States) → a new tenant where that account is **Global Administrator (direct assignment)**. The portal's *MFA enforcement (phase 2)* page — MFA for Azure CLI, PowerShell and infrastructure-as-code tools since October 2025 — was left untouched.
5. **Tenant properties:** display name changed from *Default Directory* to **Bayside Logistics Lab** (the portal header kept the old name for a while — cached until the next sign-in); country and data location: United States.
6. **Security defaults:** checked under *Properties → Manage security defaults* — **Enabled**.
7. **Authentication methods:** a portal banner asked to *migrate to the converged Authentication methods policy* (the legacy MFA and SSPR method settings stopped being manageable on 2025-09-30). The *Policies* page has no *Manage migration* button in this new tenant — it already uses the converged policy — so nothing needed migrating.
8. **Budget** on the Azure for Students subscription (*Cost Management → Budgets*, scope = the subscription): $100, resets annually, 2026-10-01 → 2027-01-30, alerts at 10, 25, 50 and 90 % of actual cost and 100 % of forecast cost, sent to a personal email (it will outlive the school account).
9. **School account invited as a B2B guest** (*Users → New user → Invite external user*, no roles) and the invitation accepted — the prerequisite for *Change directory*.
10. **Emergency access account `breakglass01`** (*Users → New user → Create new user*): *Emergency Access 01*, member user, account enabled, role **Global Administrator**. First sign-in in a private browser window: Security defaults required MFA registration (*More information required*) → Microsoft Authenticator. Signed out afterwards.
11. **Entra roles are not Azure roles:** after signing in, `breakglass01` sees *"Don't have a subscription?"*. Global Administrator is a **directory** role (users, MFA, tenant settings); access to subscriptions and resources comes from **Azure RBAC** roles such as *Owner*, which this account doesn't have. In an emergency, a Global Administrator can grant itself access to all subscriptions (*Access management for Azure resources* in the tenant properties).

### 4.2 Step 1 — directory sync with Entra Cloud Sync (2026-10-22 and 2026-10-26)
1. **Custom domain:** *Entra ID → Custom domain names → Add custom domain* `bayside.raydelmarino.com` → TXT record `MS=ms…` created on Cloudflare (name `bayside`, DNS only — [`16-…txt`](evidence/phase-4/16-cloudflare-txt-bayside-ms-verification.txt)) → **Verified**, not federated, not primary.
2. **UPN suffix in AD** (DC01, *Active Directory Domains and Trusts → Properties → UPN Suffixes*): `bayside.raydelmarino.com` added; ADUC now offers it next to `@corp.bayside.internal`.
3. **Admin accounts out of the user OU:** new OU `Bayside/Admin Accounts`, `adm.ana.torres` moved there from `Bayside/Users/IT`.
4. **UPNs changed** on `ana.torres`, `luis.mendez`, `carla.reyes` and `sofia.navarro` in one go: a saved query on `Bayside/Users`, the four users selected, *Properties → Account → UPN suffix* = `@bayside.raydelmarino.com`; checked on each user.
5. **Sync administrator:** cloud-only `adm.cloudsync@bayside.raydelmarino.com` (*Cloud Sync Admin*, member, role **Hybrid Identity Administrator** only); first sign-in registered Microsoft Authenticator.
6. **Before the install (DC01):** checkpoint `DC01 - Before Cloud Sync`; IE ESC set to *Off* for Administrators (Users stayed *On*).
7. **Agent download:** Edge on DC01 → Entra admin center as `adm.cloudsync` → *Entra Connect → Cloud Sync → Agents* (empty at first) → *Download on-premises agent* → `AADConnectProvisioningAgentSetup.exe`.
8. **Agent install and wizard:** license → *Install* → *Connect to your Active Directory domain(s)* ticked → sign in as `adm.cloudsync` → **Create gMSA** with `BAYSIDE\adm.ana.torres` → `corp.bayside.internal` already listed under *Configured domains* → summary (AD: `corp.bayside.internal\provAgentgMSA`, Entra: `adm.cloudsync`) → *Confirm* → *"Your provisioning agent installation and configuration is complete"*.
9. **Agent verified:** *Cloud sync → Agents* lists `DC01.corp.bayside.internal` as **active** (with the home public IP it connects from — redacted); on DC01, *Microsoft Azure AD Connect Agent Updater* and *Microsoft Azure AD Connect Provisioning Agent* are **Running** (*Automatic (Delayed Start)*, the provisioning agent logged on as the gMSA). IE ESC back **On** for Administrators.
10. **Configuration** (from the host's browser, not from DC01): *Cloud sync → New configuration → AD to Microsoft Entra ID sync* → domain `corp.bayside.internal`, **password hash sync** on → *Create*. Scoping filter changed from the default *All users and groups* to **Sync selected organizational units** = `OU=Users,OU=Bayside,DC=corp,DC=bayside,DC=internal`. *Properties → Basics*: device sync off, Exchange hybrid writeback off, **prevent accidental deletion** on with threshold **2**, notification email set.
11. **Test with one user:** *Provision on demand* for `CN=Ana Torres,OU=IT,OU=Users,OU=Bayside,…` → *"User 'ana.torres@bayside.raydelmarino.com' was created in Microsoft Entra ID"*; the user list shows her with *On-premises sync enabled: Yes*.
12. **Enabled:** *Review and enable* (the summary shows every setting above) → *Enable configuration* → status **Healthy**; provisioning interval **20 minutes, fixed**. The first cycle ran about seven minutes later: provisioning logs show **Create** (*Success*) for Sofia Navarro, Carla Reyes and Luis Mendez and **Update** for Ana Torres; later cycles log **Skipped** for unchanged users.
13. **Result:** 8 users in the tenant — the 4 synced users (*On-premises sync enabled: Yes*) and the 4 cloud-only accounts; **no** `adm.ana.torres`, `svc-dhcp-dns` or built-in accounts.
14. **End-to-end test:** private browser window → `myaccount.microsoft.com` as `ana.torres@bayside.raydelmarino.com` with the **same password she uses on WS01** → signed in (password hash sync works); Security defaults required MFA registration first, with no option to skip. The profile page shows *"Why can't I edit this?"* — the source of authority for a synced user is AD, so her attributes can't be changed in the cloud.
15. Checkpoint `DC01 - Before Cloud Sync` deleted once everything above was verified.

## 5. Problems & fixes

| # | Problem | Root cause | Fix |
|---|---|---|---|
| 1 | *Microsoft Entra ID → Overview* returned **401 — You don't have access**, both in the Azure portal and in the Entra admin center (`NavigationDisallowed`) | Azure for Students was activated with the school account, so the subscription sits in the **university's tenant**. There I'm *Owner* of the subscription but have no directory role, and the university restricts the Entra admin pages for non-administrators. Directory sync needs Global Administrator or Hybrid Identity Administrator rights in the tenant — impossible there | Identity goes into an own tenant (problem 2); the subscription can be moved to it later with *Change directory*. Lesson: an *Owner* of a subscription and an administrator of the tenant are different things |
| 2 | No way to get an own tenant: the personal Microsoft account signed in to *"Microsoft Services"* (Microsoft's shared tenant for consumer accounts) as a plain *User*, with *"Selected user account does not exist in tenant 'Microsoft Services'…"* for the Entra pages | The personal account had never had a tenant, and creating a workforce tenant from *Manage tenants* is limited to paying customers since late 2023 (trials and free tenants can't) | Signed up for the **Azure free account** with the personal account, which creates its own tenant with that account as Global Administrator. Card and phone verification only; nothing is charged unless the account is upgraded, and its trial subscription is not used |
| 3 | *Cloud sync → Configurations* showed a warning that an **Entra ID P1, P2 or Governance license is required** — on a free tenant, before anything was configured | The warning is about the **other direction**: *Microsoft Entra ID to AD* configurations (provisioning cloud groups into AD). Synchronizing AD to Entra ID is included in Entra ID Free (*"Sync your on-premises directory with Microsoft Entra ID"* on Microsoft's pricing page) | Read the banner's exact wording and checked Microsoft's pricing page before treating it as a blocker; the AD-to-Entra configuration was created and enabled without any license |

## 6. Lessons learned

*To be written at the end of the phase.*

## 7. Evidence (screenshot checklist)

Every screenshot below is published, redacted where needed, in [`img/phase-4/`](img/phase-4/). Unredacted originals are kept offline. ✅ = captured.

| Evidence | File | |
|---|---|---|
| Azure for Students in the university tenant, my role *Owner* | [`02a-azure-subscription-essentials-directory-university-owner.png`](img/phase-4/02a-azure-subscription-essentials-directory-university-owner.png) | ✅ |
| Entra pages blocked in the university tenant: Azure portal / Entra admin center (problem 1) | [`01-problem-entra-id-overview-no-access-401-university-tenant.png`](img/phase-4/01-problem-entra-id-overview-no-access-401-university-tenant.png), [`03-problem-entra-admin-center-navigation-disallowed-401.png`](img/phase-4/03-problem-entra-admin-center-navigation-disallowed-401.png) | ✅ |
| Personal account without a tenant: sign-in error / *Microsoft Services* tenant, role *User* (problem 2) | [`04-problem-personal-msa-no-tenant-microsoft-services.png`](img/phase-4/04-problem-personal-msa-no-tenant-microsoft-services.png), [`05-problem-personal-msa-portal-microsoft-services-tenant-user-role.png`](img/phase-4/05-problem-personal-msa-portal-microsoft-services-tenant-user-role.png) | ✅ |
| New tenant after the free-account sign-up (MFA enforcement page) / my role: Global Administrator, direct | [`06-azure-default-directory-mfa-enforcement-phase2.png`](img/phase-4/06-azure-default-directory-mfa-enforcement-phase2.png), [`07-entra-my-role-global-administrator-direct.png`](img/phase-4/07-entra-my-role-global-administrator-direct.png) | ✅ |
| Tenant renamed *Bayside Logistics Lab*, US datacenters | [`08a-entra-properties-name-bayside-logistics-lab-us-datacenters.png`](img/phase-4/08a-entra-properties-name-bayside-logistics-lab-us-datacenters.png) | ✅ |
| Security defaults enabled | [`09-entra-security-defaults-enabled.png`](img/phase-4/09-entra-security-defaults-enabled.png) | ✅ |
| Authentication methods policy (converged; SMS and voice off) | [`12-entra-auth-methods-policies-converged-no-migration-button.png`](img/phase-4/12-entra-auth-methods-policies-converged-no-migration-button.png) | ✅ |
| Budget $100 with five alert conditions | [`10-cost-management-budget-100-usd-alert-conditions.png`](img/phase-4/10-cost-management-budget-100-usd-alert-conditions.png) | ✅ |
| Users: owner (member) and school account (guest); header shows the new tenant name | [`11-entra-users-member-and-school-guest-tenant-renamed.png`](img/phase-4/11-entra-users-member-and-school-guest-tenant-renamed.png) | ✅ |
| `breakglass01`: creation review (Global Administrator) / first sign-in, no Azure RBAC role | [`13-entra-new-user-breakglass01-global-admin.png`](img/phase-4/13-entra-new-user-breakglass01-global-admin.png), [`14-entra-breakglass01-signin-ok-no-subscription.png`](img/phase-4/14-entra-breakglass01-signin-ok-no-subscription.png) | ✅ |
| Custom domain: TXT record on Cloudflare (text, capture was blocked) / domain verified in Entra | [`16-cloudflare-txt-bayside-ms-verification.txt`](evidence/phase-4/16-cloudflare-txt-bayside-ms-verification.txt), [`17-entra-custom-domain-bayside-verified.png`](img/phase-4/17-entra-custom-domain-bayside-verified.png) | ✅ |
| AD: alternative UPN suffix / `Admin Accounts` OU with the Domain Admin account / UPN suffix set on the four users / result on Ana | [`18-ad-domains-trusts-upn-suffix-bayside-raydelmarino.png`](img/phase-4/18-ad-domains-trusts-upn-suffix-bayside-raydelmarino.png), [`20-aduc-admin-accounts-ou-under-bayside-adm-ana-torres.png`](img/phase-4/20-aduc-admin-accounts-ou-under-bayside-adm-ana-torres.png), [`21-aduc-multi-user-upn-suffix-bayside-raydelmarino.png`](img/phase-4/21-aduc-multi-user-upn-suffix-bayside-raydelmarino.png), [`22-aduc-ana-torres-upn-bayside-raydelmarino.png`](img/phase-4/22-aduc-ana-torres-upn-bayside-raydelmarino.png) | ✅ |
| `adm.cloudsync`: Hybrid Identity Administrator only | [`23-entra-new-user-adm-cloudsync-hybrid-identity-admin.png`](img/phase-4/23-entra-new-user-adm-cloudsync-hybrid-identity-admin.png) | ✅ |
| IE ESC off for Administrators during the install / back on afterwards | [`25-dc01-ie-esc-administrators-off-temporary.png`](img/phase-4/25-dc01-ie-esc-administrators-off-temporary.png), [`33-dc01-ie-esc-administrators-on-restored.png`](img/phase-4/33-dc01-ie-esc-administrators-on-restored.png) | ✅ |
| Agent wizard: create gMSA / AD domain / summary (gMSA + `adm.cloudsync`) / complete | [`27-cloud-sync-agent-wizard-create-gmsa.png`](img/phase-4/27-cloud-sync-agent-wizard-create-gmsa.png), [`28-cloud-sync-agent-wizard-connect-ad-corp-bayside.png`](img/phase-4/28-cloud-sync-agent-wizard-connect-ad-corp-bayside.png), [`29-cloud-sync-agent-wizard-configuration-complete.png`](img/phase-4/29-cloud-sync-agent-wizard-configuration-complete.png), [`30-cloud-sync-agent-registered-ok.png`](img/phase-4/30-cloud-sync-agent-registered-ok.png) | ✅ |
| Agent active in Entra (public IP redacted) / services running on DC01 | [`31-entra-cloud-sync-agents-dc01-active.png`](img/phase-4/31-entra-cloud-sync-agents-dc01-active.png), [`32-dc01-services-provisioning-agent-running.png`](img/phase-4/32-dc01-services-provisioning-agent-running.png) | ✅ |
| New configuration with password hash sync / default scope *All users and groups* (before) / scope = `Bayside/Users` (after) | [`34-cloud-sync-new-configuration-corp-bayside-phs.png`](img/phase-4/34-cloud-sync-new-configuration-corp-bayside-phs.png), [`35a-cloud-sync-scoping-filter-default-all-users-BEFORE.png`](img/phase-4/35a-cloud-sync-scoping-filter-default-all-users-BEFORE.png), [`35-cloud-sync-scoping-filter-ou-bayside-users.png`](img/phase-4/35-cloud-sync-scoping-filter-ou-bayside-users.png) | ✅ |
| Provision on demand: Ana created / review before enabling | [`36-cloud-sync-provision-on-demand-ana-torres-created.png`](img/phase-4/36-cloud-sync-provision-on-demand-ana-torres-created.png), [`37-cloud-sync-review-and-enable.png`](img/phase-4/37-cloud-sync-review-and-enable.png) | ✅ |
| Result: 4 synced users, admin and service accounts not synced / provisioning logs | [`38-entra-users-4-synced-admin-not-synced.png`](img/phase-4/38-entra-users-4-synced-admin-not-synced.png), [`39-cloud-sync-provisioning-logs-create-success-skipped.png`](img/phase-4/39-cloud-sync-provisioning-logs-create-success-skipped.png) | ✅ |
| Ana signs in to the cloud with her domain password | [`40-myaccount-ana-torres-signin-synced-password.png`](img/phase-4/40-myaccount-ana-torres-signin-synced-password.png) | ✅ |
