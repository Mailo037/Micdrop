use axum_server::tls_rustls::RustlsConfig;
use rcgen::{
    BasicConstraints, CertificateParams, DnType, ExtendedKeyUsagePurpose, IsCa, KeyPair,
    KeyUsagePurpose,
};
use std::{fs, path::Path};
use time::{Duration, OffsetDateTime};

pub async fn setup(dir: &Path, ip: &str) -> Result<RustlsConfig, Box<dyn std::error::Error>> {
    let _ = rustls::crypto::ring::default_provider().install_default();
    fs::create_dir_all(dir)?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(dir, fs::Permissions::from_mode(0o700))?;
    }
    let cert = dir.join("server.der");
    let key = dir.join("key.der");
    let ca = dir.join("Micdrop.cer");
    let now = OffsetDateTime::now_utc();
    if !key.exists()
        || !ca.exists()
        || !cert.exists()
        || fs::metadata(&cert)?.modified()?.elapsed()?.as_secs() > 350 * 86400
    {
        let mut p = CertificateParams::default();
        p.distinguished_name
            .push(DnType::CommonName, format!("Micdrop {ip}"));
        p.is_ca = IsCa::Ca(BasicConstraints::Constrained(0));
        p.key_usages = vec![
            KeyUsagePurpose::KeyCertSign,
            KeyUsagePurpose::DigitalSignature,
        ];
        p.not_before = now - Duration::days(1);
        p.not_after = now + Duration::days(365);
        let root = KeyPair::generate()?;
        let issuer = p.self_signed(&root)?;
        let mut leaf = CertificateParams::new(vec![ip.into()])?;
        leaf.distinguished_name.push(DnType::CommonName, ip);
        leaf.extended_key_usages
            .push(ExtendedKeyUsagePurpose::ServerAuth);
        leaf.not_before = now - Duration::days(1);
        leaf.not_after = now + Duration::days(360);
        let pair = KeyPair::generate()?;
        let signed = leaf.signed_by(&pair, &issuer, &root)?;
        // Only the server key survives. The CA cannot sign additional certificates.
        fs::write(ca, issuer.der())?;
        fs::write(&key, pair.serialize_der())?;
        fs::write(&cert, signed.der())?;
    }
    Ok(RustlsConfig::from_der(vec![fs::read(cert)?], fs::read(key)?).await?)
}
