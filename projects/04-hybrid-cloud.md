# Phase 4 — Hybrid Cloud (Azure)

> **Status:** 🟨 In progress — step 0 done (2026-10-22): an own Microsoft Entra tenant for Bayside, MFA for every account, a cloud-only emergency access account, and a budget with alerts on the Azure credit. The hybrid identity design (directory sync, Azure Arc, Sentinel) follows once the Cloud Security class syllabus is in.
>
> **Evidence:** screenshots are published in [`img/phase-4/`](img/phase-4/) after redaction (emails, tenant and subscription IDs, the tenant's `onmicrosoft.com` domain, session/trace IDs and the university's tenant name covered with solid black boxes). The repository is scanned with gitleaks before every push.

---

## 1. Goal

Connect *Bayside Logistics* to Microsoft Azure as a hybrid company:

- A Microsoft Entra tenant that the company (me) fully controls, protected before anything is synced into it.
- Users from the on-premises Active Directory (`corp.bayside.internal`) synchronized to Entra ID.
- The lab servers managed from Azure (Azure Arc), and later their logs in Microsoft Sentinel.
- All of it on a student budget: $100 of Azure credit that expires on 2027-01-09.

## 2. Architecture (identity and billing, after step 0)

```
Own tenant "Bayside Logistics Lab" (Microsoft Entra ID Free, US datacenters)
  ├── Owner: personal Microsoft account ── Global Administrator, two-step verification
  ├── breakglass01 (cloud-only)        ── Global Administrator, MFA, emergency use only
  ├── School account (B2B guest)       ── no roles; needed to move the subscription later
  ├── Security defaults: enabled (MFA for everyone)
  └── (planned) corp.bayside.internal ── directory sync ──► Entra ID

University tenant (students can't open the Entra admin pages)
  └── Azure for Students subscription ── $100 credit, expires 2027-01-09
        └── Budget $100 with alerts at 10 / 25 / 50 / 90 % actual + 100 % forecast
```

## 3. Key design decisions

| Decision | Why |
|---|---|
| **An own tenant, not the university's** | The Azure for Students subscription was created inside the university's tenant, where a student is *Owner* of the subscription but has no directory role at all. Directory sync needs a Global Administrator or Hybrid Identity Administrator in the tenant — something no university hands to a student — and a company's identity should live in a tenant the company controls. |
| **The tenant came from an Azure free account on a personal Microsoft account** | Creating a new workforce tenant from *Manage tenants* now requires a paying customer (Microsoft restricted it in late 2023 to stop abuse), and the personal account had no tenant of its own. Signing up for the Azure free account creates one, with the account as Global Administrator. The free trial's own subscription is not used for anything: no resources, never upgraded, it disables itself after 30 days and the tenant stays. |
| **The Azure credit stays on Azure for Students; the subscription moves later** | *Change directory* is supported for Azure for Students (only *Azure for Students Starter* is excluded) and needs the same user in both tenants — so the school account was invited into the Bayside tenant as a guest. The move itself waits for the class syllabus: the course may expect the subscription in the university tenant, and I found no Microsoft documentation on whether the move affects the yearly Azure for Students renewal. |
| **Security defaults, not Conditional Access** | Conditional Access needs Entra ID P1; the tenant is on the free tier. Security defaults are free and require MFA for every user, block legacy authentication and protect admin roles. Enabled on this tenant and left on. |
| **A cloud-only emergency access account (`breakglass01`)** | The only Global Administrator was a personal Microsoft account: losing it would mean losing the tenant. Microsoft recommends cloud-only emergency accounts that don't depend on any other identity. It has MFA (Microsoft Authenticator) and is not used for daily work. A second one may follow (Microsoft recommends two). |
| **Random 24-character password for the emergency account, plus an offline copy** | Nobody types this password day to day, so it is a random string from the password manager rather than a passphrase (same rule as Phase 1's service account). The password manager is self-hosted on the home NAS, so a paper copy is kept at home in case the NAS is down on the day the account is needed. |
| **The future sync administrator will be a separate cloud-only account** | Entra Cloud Sync requires a Hybrid Identity Administrator that is not a guest user, so neither the school account (guest) nor the personal owner account fits. Privileged on-premises accounts (`adm.*`) will not be synced. |
| **A budget with alerts on the credit, from day one** | A budget only warns — it doesn't stop anything. What actually stops spending is that Azure for Students has no card attached and is disabled when the credit runs out (unless it is upgraded to pay-as-you-go, which will not be done). The alerts give early warning: the first one fires at $10. Cost data arrives with a delay of up to about a day, so alerts are not instant. |
| **Tenant display name `Bayside Logistics Lab`, data in US datacenters** | The display name is what shows in every screenshot and can be changed any time. The initial `*.onmicrosoft.com` domain was derived from the personal account and can't be renamed; whether users get that suffix or a cheap custom domain is decided with the sync design. |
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

## 5. Problems & fixes

| # | Problem | Root cause | Fix |
|---|---|---|---|
| 1 | *Microsoft Entra ID → Overview* returned **401 — You don't have access**, both in the Azure portal and in the Entra admin center (`NavigationDisallowed`) | Azure for Students was activated with the school account, so the subscription sits in the **university's tenant**. There I'm *Owner* of the subscription but have no directory role, and the university restricts the Entra admin pages for non-administrators. Directory sync needs Global Administrator or Hybrid Identity Administrator rights in the tenant — impossible there | Identity goes into an own tenant (problem 2); the subscription can be moved to it later with *Change directory*. Lesson: an *Owner* of a subscription and an administrator of the tenant are different things |
| 2 | No way to get an own tenant: the personal Microsoft account signed in to *"Microsoft Services"* (Microsoft's shared tenant for consumer accounts) as a plain *User*, with *"Selected user account does not exist in tenant 'Microsoft Services'…"* for the Entra pages | The personal account had never had a tenant, and creating a workforce tenant from *Manage tenants* is limited to paying customers since late 2023 (trials and free tenants can't) | Signed up for the **Azure free account** with the personal account, which creates its own tenant with that account as Global Administrator. Card and phone verification only; nothing is charged unless the account is upgraded, and its trial subscription is not used |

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
