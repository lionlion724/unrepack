//! Member-level selection shared by the CLI and the solid-block extractor.
//!
//! Patterns are case-insensitive. A pattern without a slash matches a basename;
//! '*' and '?' stay within one path component; '**' may cross directories.

use std::collections::HashMap;
use std::path::Path;

use anyhow::{Result, ensure};

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Selection {
    patterns: Vec<String>,
}

impl Selection {
    pub fn new(patterns: Vec<String>) -> Result<Self> {
        let patterns: Vec<String> = patterns
            .into_iter()
            .map(|p| normalize(&p))
            .filter(|p| !p.is_empty())
            .collect();
        ensure!(
            !patterns.is_empty(),
            "at least one non-empty include pattern is required"
        );
        ensure!(
            patterns
                .iter()
                .all(|p| !p.contains('\n') && !p.contains('\r')),
            "include patterns must each fit on one line"
        );
        Ok(Self { patterns })
    }

    pub fn patterns(&self) -> &[String] {
        &self.patterns
    }

    pub fn matches_path(&self, path: &Path) -> bool {
        let path = key(path);
        self.patterns.iter().any(|pattern| {
            if pattern.ends_with('/') {
                path.starts_with(pattern.as_str())
            } else if !pattern.contains('/') {
                let base = path.rsplit('/').next().unwrap_or(&path);
                glob_match(pattern, base)
            } else {
                glob_match(pattern, &path)
            }
        })
    }
}

/// A stable, case-insensitive archive path key, independent of host separators.
pub fn key(path: &Path) -> String {
    path.to_string_lossy()
        .replace('\\', "/")
        .trim_start_matches("./")
        .to_lowercase()
}

fn normalize(pattern: &str) -> String {
    pattern
        .trim()
        .replace('\\', "/")
        .trim_start_matches("./")
        .to_lowercase()
}

/// Small glob matcher: '*' and '?' stop at '/', while '**' can cross it.
fn glob_match(pattern: &str, value: &str) -> bool {
    let p: Vec<char> = pattern.chars().collect();
    let v: Vec<char> = value.chars().collect();

    fn go(
        p: &[char],
        v: &[char],
        pi: usize,
        vi: usize,
        memo: &mut HashMap<(usize, usize), bool>,
    ) -> bool {
        if let Some(&answer) = memo.get(&(pi, vi)) {
            return answer;
        }
        let answer = if pi == p.len() {
            vi == v.len()
        } else {
            match p[pi] {
                '*' => {
                    let double = p.get(pi + 1) == Some(&'*');
                    let mut next = pi + if double { 2 } else { 1 };
                    while p.get(next) == Some(&'*') {
                        next += 1;
                    }
                    // "**/name" also matches "name" at the root.
                    let root_match =
                        double && p.get(next) == Some(&'/') && go(p, v, next + 1, vi, memo);
                    if root_match || go(p, v, next, vi, memo) {
                        true
                    } else {
                        let mut at = vi;
                        let mut matched = false;
                        while at < v.len() && (double || v[at] != '/') {
                            at += 1;
                            if go(p, v, next, at, memo) {
                                matched = true;
                                break;
                            }
                        }
                        matched
                    }
                }
                '?' => vi < v.len() && v[vi] != '/' && go(p, v, pi + 1, vi + 1, memo),
                c => vi < v.len() && c == v[vi] && go(p, v, pi + 1, vi + 1, memo),
            }
        };
        memo.insert((pi, vi), answer);
        answer
    }

    go(&p, &v, 0, 0, &mut HashMap::new())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn exact_names_and_globs_match_case_insensitively() {
        let s = Selection::new(vec![
            r"Data\level_3*".into(),
            "**/movie?.pak".into(),
            "root.ini".into(),
        ])
        .unwrap();
        assert!(s.matches_path(Path::new("DATA/LEVEL_3.PAK")));
        assert!(s.matches_path(Path::new("data/level_30.pak")));
        assert!(s.matches_path(Path::new("extras/cutscene/movie1.pak")));
        assert!(s.matches_path(Path::new("root.ini")));
        assert!(!s.matches_path(Path::new("data/level_2.pak")));
    }

    #[test]
    fn a_directory_prefix_selects_its_descendants() {
        let s = Selection::new(vec!["Data/".into()]).unwrap();
        assert!(s.matches_path(Path::new("data/sub/file.bin")));
        assert!(!s.matches_path(Path::new("other/data/file.bin")));
    }

    #[test]
    fn a_basename_pattern_matches_any_directory() {
        let s = Selection::new(vec!["*.pak".into()]).unwrap();
        assert!(s.matches_path(Path::new("one/two/game.pak")));
        assert!(!s.matches_path(Path::new("one/two/game.bin")));
    }
}
