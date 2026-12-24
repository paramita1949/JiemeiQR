// Public verification trust root. Never include an issuer private key here.
const licenseRepository = 'Booyong/JIEMEI-LICENSES';
const licensePublicKey =
    'jiemei-issuer-v1:bqaIGGBh7JTQ9MbizpWnvIQJBBTY48BAbEnAKsFWlo0=';
const licenseAccelerators = <String>[
  'https://githubproxy.cc/',
  'https://ghproxy.net/',
  'https://gh-proxy.com/'
];
const licensePublicKeySha256 =
    '998ef1dc952b69bdd002ece5148176554cc44c6c4ee50aafb7ff65c675ab92d1';
const approvedLicenseAccounts = <String>[
  'jm',
  'jm01',
  'jm02',
  'jm03',
  'jm04',
  'jm05',
  'jm06',
  'jm07',
  'jm08',
  'jm09',
  'jm10'
];

// Public heartbeat routes only, in approved failover order. Never GitHub fallback.
const licenseHeartbeatHosts = <String>[
  'https://jm.yongmu.com.cn',
  'https://jm.019890311.xyz',
  'https://jiemei-license-admin.pages.dev',
];
