# settings

Organization and account settings. The settings drawer mirrors the web panel's
information architecture and exposes two groups:

- **Organization:** General, Team, Permissions, API Keys, Audit Logs, Billing.
- **Account:** Security, Data Import.

The canonical paths live in `AppRoutes` and use the `/settings/*` namespace.
Legacy `/settings`, `/api-keys`, and `/audit` links redirect into that namespace.

## Organization

| Surface | Visibility and mutation boundary | Implementation |
| --- | --- | --- |
| General | The organization-name card is visible to every authenticated member; rename requires `OrganizationManagement` (`2`) and Save lives in a pinned full-width footer | `SettingsPage`, `SettingsCubit`, `OrgSettingsSection` |
| Team | Member list is visible to every member; compact member rows show identity; roles and joined date live in Details; invitations require `AddUser` (`1`); member-role changes require `OrganizationManagement` (`2`) | `TeamPage`, member/invitation detail pages, `TeamCubit` |
| Permissions | Route and drawer item require `OrganizationManagement` (`2`) | `PermissionsPage`, `PermissionRolePage`, `PermissionsCubit` |
| API Keys | Read requires `ReadApiKey` (`4096`); mutations require `WriteApiKey` (`8192`) | presentation remains in the `api_keys` feature |
| Audit Logs | Route and drawer item require `AuditView` (`128`) | presentation remains in the `audit` feature |
| Billing | Visible to every member | Honest placeholder; the backend Billing module does not exist yet |

The drawer hides unauthorized destinations and the router repeats the same
checks. These client checks are affordances only; the backend remains the
authorization boundary.

The immutable system Administrator role deliberately carries the all-bits
`int.MaxValue` mask, so it passes every permission affordance and route guard.
The system User role carries only `VaultCreate | VaultManage` and does not gain
organization-management access. The all-bits value must not be normalized to
zero as a legacy sentinel.

Invite-member and create-role sheets are pushed on the root navigator and hide
the Shell bottom navigation for their full lifetime. This keeps the modal
barrier and canonical action footer above Shell-owned navigation and FABs.
Create Role uses the shared drag handle. Invite Member intentionally omits it:
device review rejected the extra top line on this focused action sheet, and a
widget regression test preserves that accepted variant.
Invite Member loads the authoritative `seatUsage` and `seatLimit` returned by
`GET /api/org`; it never derives capacity from the rendered member list. The
backend remains authoritative at submit time. An
`organization-seat-limit-reached` conflict keeps the email draft and renders a
localized inline error inside the sheet. When the authoritative capacity is
already full, the e-mail and role form is not rendered; the sheet shows focused
seat guidance, a compact usage ratio with a progress bar, and a single primary
Manage seats action. With free capacity, Manage seats is omitted from the invite
form so it does not compete with Send invitation. A late backend seat-limit
conflict keeps Manage seats secondary inside the preserved form. Manage seats
opens the existing honest Billing placeholder until paid seat-quantity
management ships.

Team loads the public member directory for all callers. Invitation collections
and invitation-safe roles are fetched only for callers with `AddUser`; the
caller-aware full role catalogue is fetched only with
`OrganizationManagement`. Supported mutations are invite, cancel, resend,
change an invitation's initial role, and replace a member's complete role set.
Invitation details use EntryFieldRow labels and paired Resend/Cancel actions.
The edit FAB opens a root full-screen role editor; Save stays in its pinned
form footer. Canceling the editor discards its draft. Resend becomes
enabled at the authoritative cooldown deadline without reopening the screen.
There is intentionally no mobile invitation-acceptance deep link: mobile does
not yet own an approved contract for replacing the active organization session.

Role editing is caller-aware. System roles and custom roles with
`canAssign == false` are read-only. Member-role controls also disable the owner,
higher-permission peers, and roles the caller cannot delegate. Already assigned
non-delegable roles stay visible and remain in the submitted complete role set.
The backend revalidates every operation. A
`organization-role-grant-manage-cutover-unavailable` conflict is mapped to a
dedicated localized error so the draft remains intact and the fail-closed
cutover state is explained; unrelated HTTP 409 responses stay generic.

## Account

`SecurityPage` groups the existing password-change and TOTP surfaces. It also
shows the OS-confirmed AutoFill provider status and user-initiated setup action
shared with Home; see [AutoFill activation](autofill.md#provider-activation-and-status). The TOTP
entry follows `GET /api/account`, as on the web: it is shown only when `kdf` is
present with `credentialRevision > 0` (accounts that signed in with Google have
one after setup), and the enroll endpoint's 404 remains the fallback. Without a
password credential, OAuth sign-ins receive an explanatory read-only state. `DataImportPage` hands off to
the existing `ImportVaultPickerPage`; file parsing, validation, encryption, and
upload stay in the established import flow and no plaintext is persisted by
Settings.

## Layers

- **Cubits:** `SettingsCubit`, `TeamCubit`, `PermissionsCubit`.
- **Domain:** organization/member/role/invitation entities and the shared
  `SettingsRepository` boundary.
- **Data:** `SettingsRemoteDataSource` covers `/api/org`, `/api/api-keys`, and
  `/api/organization/*`; `SettingsRepositoryImpl` maps Dio failures to typed
  `SettingsErrorKind` values.
- **Presentation:** General, Team, Permissions, Billing, Security, and Data
  Import pages plus shared Settings errors, permission fields, and the
  `RoleNameRow`/`SystemRoleBadge` used by role lists, details, and member
  assignment so the marker stays right-aligned beside the role name.
- **Lifetime:** organization member, invitation, and role collections live only
  in Cubit state. They are never persisted and are not reused as the Audit actor
  directory.

**⚠ Architecture smell — owns another feature's domain.** The `ApiKey` domain entity and the API-key data layer live **here** (`settings/domain/`, `settings/data/`), but the `api_keys` feature provides the UI. So `api_keys` presentation imports `settings/domain/entities/api_key.dart` and `settings/presentation/widgets/settings_error_text.dart`. If you touch API-key data/domain, you edit it under `settings`, not `api_keys`. The AppBar title here duplicates the `AppBarTitle` pattern — see the Shared Widget Catalog in [../../../CLAUDE.md](../../../CLAUDE.md).

General intentionally contains only the organization-name card. Member details
belong to Team, and the static source-tree licence inventory remains available
in `THIRD_PARTY_NOTICES.md` without a dedicated General-screen row.

**Cross-feature deps:** provides domain/data to `api_keys`; links to the existing
authentication security and Vault import flows; routed from `shell`.

Account analytics and email preferences use the shared [privacy feature](privacy.md).
Optional privacy choices appear on first entry to the ready application, after registration, verification, setup and unlock; `/settings/privacy` exposes later changes.

The Privacy drawer item is a sheet action over the current screen, preserving its
route and unsaved state. Direct `/settings/privacy` links use Security behind the
sheet and settle on `/settings/security` when dismissed.

General Save, Team member/invitation Save and editable Permission Role Save use
`AppActionFooter` for one shared bottom safe-area contract. Their hosts leave
bottom inset ownership to the footer, so system navigation cannot cover actions.

## Current presentation contract

See `docs/design/mobile-ui-alignment.md` (Current approved UI contract). Resource
lists reuse AppRecordList/AppRecordRow; metadata uses read-only details and root
Edit routes with one pinned AppActionFooter. Member edit contains role selection
only; email and joined metadata stay in read-only Details. Preserve permission guards.

Root role, member and invitation editors use `pushSettingsEditor`: losing the
required permission, locking/signing out or closing the owning Cubit removes
the exact editor route. In-flight settings work ignores results after disposal.

## Emergency Kit (Security)

Security links to `/settings/emergency-kit` (`EmergencyKitSettingsPage`,
`secret_key` feature). The page requires an unlocked session and shows only a
masked Secret Key (`PSK2-••••••-••••••-…-••` plus the last four symbols). Before
re-creating the kit the user re-enters the master password; the cubit derives
the security-version-2 master key from it and the device Secret Key and
compares it in constant time with the unlocked session's master key, without a
network call. A device without a stored Secret Key shows an explanatory state.
The PDF is built on the device by `EmergencyKitPdfService` and shared through
the system sheet from a private temporary copy deleted when the sheet closes.

Security also links **Devices** (`/settings/add-device`), which approves a new
phone or browser by sealing the Secret Key to the code it shows; see
[secret_key](secret-key.md).
