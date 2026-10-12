use anyhow::{Context, Result};
use sha2::{Digest, Sha256};
use std::path::{Path, PathBuf};
use tokio::io::AsyncReadExt;

pub fn key(bytes: &[u8]) -> String {
    format!("{:x}", Sha256::digest(bytes))
}

pub fn root() -> PathBuf {
    directories::BaseDirs::new()
        .map(|d| d.cache_dir().join("vitrilyr"))
        .unwrap_or_else(|| std::env::temp_dir().join(format!("vitrilyr-{}", std::process::id())))
}

pub async fn read(path: &Path, max: u64) -> Option<Vec<u8>> {
    let file = tokio::fs::File::open(path).await.ok()?;
    if file.metadata().await.ok()?.len() > max {
        return None;
    }
    let mut bytes = Vec::new();
    file.take(max.saturating_add(1))
        .read_to_end(&mut bytes)
        .await
        .ok()?;
    (bytes.len() as u64 <= max).then_some(bytes)
}

pub async fn write(path: &Path, data: &[u8]) -> Result<()> {
    let parent = path.parent().context("Cache path has no parent")?;
    tokio::fs::create_dir_all(parent).await?;
    let temporary = path.with_extension(format!("tmp-{}", std::process::id()));
    tokio::fs::write(&temporary, data).await?;
    tokio::fs::rename(temporary, path).await?;
    Ok(())
}

/// Deletes the least recently written files until the directory fits in `max` bytes.
pub async fn evict(directory: &Path, max: u64) -> Result<()> {
    let mut entries = Vec::new();
    let mut listing = tokio::fs::read_dir(directory).await?;
    while let Some(entry) = listing.next_entry().await? {
        let metadata = entry.metadata().await?;
        if metadata.is_file() {
            let modified = metadata.modified().unwrap_or(std::time::UNIX_EPOCH);
            entries.push((modified, metadata.len(), entry.path()));
        }
    }
    let mut total: u64 = entries.iter().map(|(_, size, _)| size).sum();
    entries.sort_by_key(|(modified, _, _)| *modified);
    for (_, size, path) in entries {
        if total <= max {
            break;
        }
        tokio::fs::remove_file(&path).await?;
        total -= size;
    }
    Ok(())
}

/// Runs [`evict`] in the background; a failed clean-up only delays the next one.
pub fn evict_later(directory: PathBuf, max: u64) {
    tokio::spawn(async move {
        if let Err(error) = evict(&directory, max).await {
            tracing::debug!(%error, "Cache eviction skipped");
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    #[tokio::test]
    async fn read_limit_also_applies_to_files_without_a_reported_size() {
        let path = Path::new("/proc/self/status");
        assert_eq!(std::fs::metadata(path).unwrap().len(), 0);
        assert!(read(path, 8).await.is_none());
        assert!(read(path, 128 * 1024).await.is_some());
    }
    #[tokio::test]
    async fn cache_creates_directories_and_bounds_reads() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("nested/test.json");
        assert!(read(&path, 50).await.is_none());
        write(&path, b"hello").await.unwrap();
        assert_eq!(read(&path, 50).await.unwrap(), b"hello");
        assert!(read(&path, 4).await.is_none());
    }
    #[tokio::test]
    async fn eviction_removes_oldest_files_first() {
        let dir = tempfile::tempdir().unwrap();
        for (name, age) in [("old", 300), ("middle", 200), ("new", 100)] {
            let path = dir.path().join(name);
            std::fs::write(&path, [0u8; 10]).unwrap();
            let time = std::time::SystemTime::now() - std::time::Duration::from_secs(age);
            std::fs::File::options()
                .write(true)
                .open(&path)
                .unwrap()
                .set_modified(time)
                .unwrap();
        }
        evict(dir.path(), 20).await.unwrap();
        assert!(!dir.path().join("old").exists());
        assert!(dir.path().join("middle").exists());
        assert!(dir.path().join("new").exists());
        evict(dir.path(), 100).await.unwrap();
        assert!(dir.path().join("middle").exists());
    }
}
