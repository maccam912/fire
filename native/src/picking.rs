// Intersect the camera ray with each short section of the thinning log.
// Taking the nearest entry on a finite cylinder also lets the user pick a
// saw cut end-on. Only expand the target for touch if the exact ray missed.
use crate::fuel::Log;
use glam::Vec3;

fn hit(log: &Log, eye: Vec3, ray: Vec3, padding: f32) -> f32 {
    let rel = eye - log.base;
    let x = rel.dot(log.axis);
    let dx = ray.dot(log.axis);
    let offset = rel - log.axis * x;
    let dir = ray - log.axis * dx;
    let a = dir.length_squared();
    let b = dir.dot(offset);
    let c = offset.length_squared();
    let step = log.length / log.profile.len() as f32;
    let mut nearest = f32::INFINITY;
    for (i, radius) in log.profile.iter().enumerate() {
        let start = step * i as f32 - log.length * 0.5;
        let end = start + step;
        let (mut near, mut far) = (0_f32, nearest);
        if dx.abs() > 1e-6 {
            let t1 = (start - padding - x) / dx;
            let t2 = (end + padding - x) / dx;
            near = near.max(t1.min(t2));
            far = far.min(t1.max(t2));
        } else if x < start - padding || x > end + padding {
            continue;
        }
        let dist = c - (radius + padding).powi(2);
        if a > 1e-8 {
            let d = b * b - a * dist;
            if d < 0. {
                continue;
            }
            near = near.max((-b - d.sqrt()) / a);
            far = far.min((-b + d.sqrt()) / a);
        } else if dist > 0. {
            continue;
        }
        if near <= far {
            nearest = near;
        }
    }
    nearest
}

pub fn pick(logs: &[Log], eye: Vec3, ray: Vec3, tolerance: f32) -> u32 {
    for padding in [0., tolerance] {
        let mut nearest = f32::INFINITY;
        let mut id = 0;
        for log in logs {
            if log.r / log.radius < 0.33 {
                continue;
            }
            let t = hit(log, eye, ray, padding);
            if t < nearest {
                id = log.id;
                nearest = t;
            }
        }
        if id != 0 {
            return id;
        }
    }
    0
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::fuel::Pile;

    #[test]
    fn picks_nearest_cut_or_side_and_respects_thinning() {
        let mut pile = Pile::small(0.18);
        pile.logs.truncate(2);
        for l in &mut pile.logs {
            l.axis = Vec3::X;
            l.base = Vec3::ZERO;
            l.profile.fill(0.04);
        }
        pile.logs[1].base.z = 0.2;
        let logs = &mut pile.logs;
        let id = logs[0].id;
        assert_eq!(pick(logs, Vec3::Z, -Vec3::Z, 0.), logs[1].id);
        assert_eq!(pick(logs, Vec3::X, -Vec3::X, 0.), id);
        assert_eq!(pick(logs, Vec3::Y, Vec3::Y, 0.), 0);
        logs[1].profile.fill(0.01);
        let edge = Vec3::new(0., 0.025, 1.);
        assert_eq!(pick(logs, edge, -Vec3::Z, 0.02), id);
        let miss = Vec3::new(0., 0.05, 1.);
        assert_eq!(pick(logs, miss, -Vec3::Z, 0.), 0);
        assert_eq!(pick(logs, miss, -Vec3::Z, 0.015), id);
    }
}
