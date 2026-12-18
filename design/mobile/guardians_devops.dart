// `scenario=devops`: an ordinary member who connected 20 Agents. Synthetic.
import 'package:mobile_palladin/features/grants/domain/entities/grant.dart';

const devopsId = 'demo-kamil';

typedef DevopsVault = (
  String id,
  String name,
  String icon,
  String color,
  Set<String> members,
  List<String> entries,
);

const devopsVaults = <DevopsVault>[
  (
    'devops-ci',
    'CI/CD',
    'terminal',
    '#10B981',
    {devopsId, 'demo-piotr'},
    ['GitHub Actions', 'Registry kontenerów'],
  ),
  (
    'devops-k8s',
    'Kubernetes',
    'computer',
    '#60A5FA',
    {devopsId, 'demo-piotr'},
    ['Klaster produkcyjny', 'Klaster stagingowy'],
  ),
  (
    'devops-mon',
    'Monitoring',
    'dns',
    '#A78BFA',
    {devopsId, 'demo-ania'},
    ['Grafana Cloud', 'PagerDuty'],
  ),
  (
    'devops-db',
    'Bazy danych',
    'database',
    '#FFAB87',
    {devopsId, 'demo-user'},
    ['PostgreSQL prod', 'Kopie zapasowe S3'],
  ),
  (
    'devops-aws',
    'Chmura AWS',
    'cloud',
    '#60A5FA',
    {devopsId, 'demo-user'},
    ['Konto główne AWS', 'Route 53'],
  ),
  (
    'devops-release',
    'Sekrety wydań',
    'vpn_key',
    '#E54645',
    {devopsId, 'demo-piotr'},
    ['Klucz podpisu aplikacji', 'Token App Store'],
  ),
];

typedef DevopsAgent = (
  int number,
  String name,
  String? icon,
  String status,
  List<String> vaults,
  bool guardedByPiotr,
);

const devopsAgents = <DevopsAgent>[
  (1, 'Deploy prod', 'terminal', 'active', ['ci', 'k8s', 'release'], true),
  (2, 'Deploy staging', 'terminal', 'active', ['ci', 'k8s'], false),
  (3, 'Rollback', 'terminal', 'active', ['k8s', 'release'], true),
  (4, 'Backup baz', 'data_object', 'active', ['db', 'aws'], false),
  (5, 'Odtwarzanie backupu', 'data_object', 'active', ['db', 'aws'], false),
  (6, 'Rotacja certyfikatów', 'api', 'active', ['k8s', 'aws'], false),
  (7, 'Skaner podatności', 'api', 'active', ['ci', 'k8s'], false),
  (8, 'Aktualizacje zależności', 'code', 'active', ['ci'], false),
  (9, 'Migracje schematu', 'data_object', 'active', ['db', 'release'], true),
  (10, 'Monitor kosztów AWS', 'cloud', 'active', ['aws', 'mon'], false),
  (11, 'Sprzątanie logów', 'dns', 'active', ['mon'], false),
  (12, 'Alerty dyżurne', 'dns', 'active', ['mon'], false),
  (13, 'Testy obciążeniowe', 'computer', 'active', ['k8s', 'mon'], false),
  (14, 'Provisioning klastrów', 'cloud', 'active', ['k8s', 'aws'], false),
  (15, 'Terraform plan', 'code', 'active', ['aws'], false),
  (16, 'Terraform apply', 'code', 'active', ['aws'], false),
  (17, 'Odnawianie DNS', 'dns', 'active', ['aws'], false),
  (18, 'Audyt uprawnień IAM', null, 'pending', [], false),
  (19, 'Raport SLA', null, 'pending', [], false),
  (20, 'Stary runner CI', 'terminal', 'deactivated', [], false),
];

/// (agent number, vault, entry index, hours ago, method)
const devopsAccess = <(int, String, int, int, GrantMethod)>[
  (1, 'ci', 0, 3, GrantMethod.exec),
  (1, 'k8s', 0, 3, GrantMethod.exec),
  (1, 'release', 0, 30, GrantMethod.exec),
  (2, 'k8s', 1, 5, GrantMethod.exec),
  (3, 'k8s', 0, 50, GrantMethod.exec),
  (4, 'db', 0, 8, GrantMethod.exec),
  (4, 'aws', 0, 8, GrantMethod.exec),
  (5, 'db', 1, 70, GrantMethod.get),
  (6, 'aws', 1, 20, GrantMethod.exec),
  (7, 'ci', 1, 9, GrantMethod.get),
  (9, 'db', 0, 26, GrantMethod.exec),
  (10, 'aws', 0, 2, GrantMethod.get),
  (11, 'mon', 0, 12, GrantMethod.exec),
  (12, 'mon', 1, 1, GrantMethod.inject),
  (14, 'k8s', 1, 40, GrantMethod.exec),
  (15, 'aws', 0, 6, GrantMethod.exec),
  (16, 'aws', 0, 6, GrantMethod.exec),
  (17, 'aws', 1, 90, GrantMethod.exec),
];

/// (agent number, vault, entry index, minutes ago, method, reason)
const devopsRequests = <(int, String, int, int, GrantMethod, String)>[
  (1, 'release', 1, 2, GrantMethod.exec, 'Publikacja wersji 4.2 w App Store.'),
  (2, 'ci', 0, 4, GrantMethod.exec, 'Wdrożenie gałęzi release na staging.'),
  (4, 'db', 1, 7, GrantMethod.exec, 'Nocna kopia bazy produkcyjnej.'),
  (10, 'aws', 1, 11, GrantMethod.get, 'Zestawienie kosztów za grudzień.'),
  (12, 'mon', 0, 15, GrantMethod.inject, 'Potwierdzenie alertu dyżurnego.'),
  (13, 'k8s', 1, 22, GrantMethod.exec, 'Test obciążenia przed wydaniem.'),
  (9, 'release', 0, 31, GrantMethod.exec, 'Podpisanie migracji schematu.'),
];
