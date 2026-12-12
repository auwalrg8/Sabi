// Public test vectors (well-known addresses and BIP test keys). None of these
// keys hold funds; they are published in BIPs and the Shorguard test suite.

/// Coinbase of the genesis block (pays to P2PK).
const genesisTx =
    '01000000010000000000000000000000000000000000000000000000000000000000000000ffffffff4d04ffff001d0104455468652054696d65732030332f4a616e2f32303039204368616e63656c6c6f72206f6e206272696e6b206f66207365636f6e64206261696c6f757420666f722062616e6b73ffffffff0100f2052a01000000434104678afdb0fe5548271967f1a67130b7105cd6a828e03909a67962e0ea1f61deb649f6bc3f4cef38c4f35504e51ec112de5c384df7ba0b8d578a4c702b6bf11d5fac00000000';

const genesisP2pkh = '1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa';

/// BIP-173 P2WPKH example.
const segwitV0 = 'bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4';

/// BIP-86 first receive address.
const taproot =
    'bc1p5cyxnuxmeuwuvkwfem96lqzszd02n6xdcjrs20cac6yqjjwudpxqkedrcr';

const p2sh = '3J98t1WpEZ73CNmQviecrnyiWrnqRhWNLy';

/// BIP-173 testnet P2WPKH example.
const testnetSegwit = 'tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx';

/// BIP-32 test vector 1, master public key.
const xpub =
    'xpub661MyMwAqRbcFtXgS5sYJABqqG9YLmC4Q1Rdap9gSE8NqtwybGhePY2gZ29ESFjqJoCu1Rupje8YtGqsefD265TMg7usUDFdp6W1EGMcet8';

/// BIP-32 test vector 1, master private key.
const xprv =
    'xprv9s21ZrQH143K3QTDL4LXw2F7HEK3wJUD2nW2nRk4stbPy6cq3jPPqjiChkVvvNKmPGJxWUtg6LnF5kejMRNNU3TGtRBeJgk33yuGBxrMPHi';

/// Bitcoin wiki WIF examples.
const wifUncompressed = '5HueCGU8rMjxEXxiPuD5BDku4MkFqeZyd4dZ1jvhTVqvbTLvyTJ';
const wifCompressed = 'KwdMAjGmerYanjeui5SHS7JkmpZvVipYvB2LJGU1ZxJwYvP98617';

/// BIP-39 all-zero entropy phrase.
const mnemonic12 =
    'abandon abandon abandon abandon abandon abandon abandon abandon abandon '
    'abandon abandon about';
