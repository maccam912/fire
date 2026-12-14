//! Rigid logs in metres, seconds and kilograms. The gas step is too long for a
//! falling stick, so take shorter gravity/contact steps independently of drying.
use super::*;
use glam::{Mat3, Quat};

const SUBSTEPS: usize = 4;
const H: f32 = DT / SUBSTEPS as f32;
const SKIN: f32 = 0.002;
const G: f32 = 9.81;

impl Log {
    // A new piece is laid near the centre, preferably beside the highest
    // log. Dragging still lets the user place one on any precarious edge.
    pub(super) fn place_near_center(&mut self, below: &[Log], bed: &AshBed) {
        let Some(top) = below.iter().max_by(|a, b| a.base.y.total_cmp(&b.base.y)) else {
            self.place_on(below, bed);
            return;
        };
        let mut best = (f32::INFINITY, self.axis, Vec3::ZERO);
        let gap = top.r + self.r + 0.006;
        for axis in [self.axis, top.axis.with_y(0.).normalize_or(Vec3::X)] {
            self.axis = axis;
            for offset in [0., gap, -gap, 0.12, -0.12] {
                self.base = axis.cross(Vec3::Y) * offset;
                self.contain();
                self.place_on(below, bed);
                let score = self.base.y + offset.abs() * 0.18;
                if score < best.0 {
                    best = (score, axis, self.base);
                }
            }
        }
        self.axis = best.1;
        self.base = best.2;
        self.orient();
    }

    // Dragging is a direct edit, including while paused. Start the piece just
    // touching the highest obstacle and let contact forces decide how it tips.
    pub(super) fn place_on(&mut self, below: &[Log], bed: &AshBed) {
        let mut y = 0.;
        for k in 0..=AX {
            let t = (k as f32 / AX as f32 - 0.5) * self.length;
            let point = self.base.with_y(0.) + self.axis * t;
            let r = self.radius_at(t);
            y = f32::max(y, r + bed.height(point) * 0.82);
            for b in below {
                let projected = b.axis.with_y(0.);
                let u = (point - b.base).dot(projected) / projected.length_squared().max(1e-6);
                if u.abs() > b.length * 0.5 + self.axis.cross(projected).length() * r {
                    continue;
                }
                let u = u.clamp(-b.length * 0.5, b.length * 0.5);
                let q = b.base + b.axis * u;
                let dy2 =
                    (r + b.radius_at(u) * b.foot()).powi(2) - q.with_y(0.).distance_squared(point);
                if dy2 > 0. && b.foot() > 0. {
                    y = y.max(q.y + dy2.sqrt());
                }
            }
        }
        self.base.y = y;
        self.orient();
    }

    // Both editing and rolling keep the projected corners inside the stones.
    pub(super) fn contain(&mut self) {
        let center = self.base.with_y(0.);
        let direction = center.normalize_or_zero();
        let flat = self.axis.with_y(0.).normalize_or_zero();
        let half = 0.5 * self.length;
        let span = half * direction.dot(flat).abs() + self.radius * direction.cross(flat).length();
        let limit =
            (span * span + PIT_RADIUS.powi(2) - half * half - self.radius.powi(2)).sqrt() - span;
        if center.length_squared() > limit * limit {
            self.base = direction * limit + self.base.y * Vec3::Y;
            self.velocity -= direction * self.velocity.dot(direction).max(0.);
        }
    }

    fn integrate(&mut self, center: Vec3) {
        // Carry the bark frame as well as the axis through a rigid rotation.
        let rotation = Quat::from_scaled_axis(self.spin * H);
        // Translation follows the mass centre when one end is heavier.
        self.base = center + self.velocity * H + rotation * (self.base - center);
        let side = self.axis.cross(Vec3::Y).normalize_or(Vec3::Z);
        let moved_side = rotation * side;
        self.axis = (rotation * self.axis).normalize();
        let new_side = self.axis.cross(Vec3::Y).normalize_or(Vec3::Z);
        self.roll += new_side
            .cross(moved_side)
            .dot(self.axis)
            .atan2(new_side.dot(moved_side));
        self.contain();
    }
}

// Moment of inertia of a solid cylinder. Update the mass as water, wood and
// char disappear. The small lower bound keeps crumbling embers well conditioned.
struct Body {
    center: Vec3,
    inv_mass: f32,
    inv_inertia: Mat3,
    extent: Vec3,
}
impl Body {
    fn new(log: &Log) -> Self {
        // Account for asymmetric drying and burn-through along the grain.
        // A slight taper also breaks the exact symmetry of centred towers.
        let mut mass = 0.;
        let mut first = 0.;
        for (i, patch) in log.patches.iter().enumerate() {
            let x = (i % AX) as f32 + 0.5;
            let w = patch.wood + patch.charred + patch.water;
            mass += w;
            first += w * x;
        }
        let direction = if log.source.is_multiple_of(2) {
            1.
        } else {
            -1.
        };
        let taper = direction * 0.019;
        let offset = (first / AX as f32 - 0.5 * mass) / mass.max(0.04 * N as f32) + taper;
        let inv_mass = 1. / (log.volume() * 510. * (mass / N as f32).max(0.04));
        let r2 = log.r.powi(2);
        let axial = 2. * inv_mass / r2;
        let across = 12. * inv_mass / (log.length.powi(2) + 3. * r2);
        let u = log.axis;
        let along = Mat3::from_cols(u * u.x, u * u.y, u * u.z);
        Self {
            center: log.base + log.axis * (offset * log.length),
            inv_mass,
            inv_inertia: Mat3::IDENTITY * across + along * (axial - across),
            extent: log.axis.abs() * (0.5 * log.length) + Vec3::splat(log.radius + SKIN),
        }
    }

    fn effective_inverse(&self, arm: Vec3, direction: Vec3) -> f32 {
        let torque = arm.cross(direction);
        self.inv_mass + torque.dot(self.inv_inertia * torque)
    }

    fn apply(&self, log: &mut Log, arm: Vec3, impulse: Vec3) {
        log.velocity += impulse * self.inv_mass;
        log.spin += self.inv_inertia * arm.cross(impulse);
    }
}

#[derive(Clone, Copy, Default)]
struct Hit {
    point: Vec3,
    normal: Vec3,
    gap: f32,
}

// Positive normal points from obstacle b toward a. A negative gap is overlap.
struct Collision {
    a: usize,
    b: Option<usize>,
    hit: Hit,
    normal_impulse: f32,
    tangent_impulse: Vec3,
    resistance: Vec3,
}
impl Collision {
    fn new(a: usize, b: Option<usize>, hit: Hit) -> Self {
        Self {
            a,
            b,
            hit,
            normal_impulse: 0.,
            tangent_impulse: Vec3::ZERO,
            resistance: Vec3::ZERO,
        }
    }

    fn solve(&mut self, logs: &mut [Log], bodies: &[Body]) {
        let Hit { point, normal, gap } = self.hit;
        let velocity = |i: usize| logs[i].velocity + logs[i].spin.cross(point - bodies[i].center);
        let relative = velocity(self.a) - self.b.map(velocity).unwrap_or_default();
        let effective = |direction: Vec3| {
            let inverse =
                |i: usize| bodies[i].effective_inverse(point - bodies[i].center, direction);
            inverse(self.a) + self.b.map(inverse).unwrap_or_default()
        };
        // Resolve approaching speeds with no bounce. Close a small fraction
        // of penetration each step to prevent a stack slowly sinking.
        let target = (-gap.max(0.) - 0.23 * (gap + 0.00025).min(0.)).min(0.003) / H;
        let normal_speed = relative.dot(normal);
        let impulse = (target - normal_speed) / effective(normal);
        let support = (self.normal_impulse + impulse).max(0.);
        let mut change = normal * (support - self.normal_impulse);
        self.normal_impulse = support;

        // Coulomb friction at the contact, not the centre, couples sliding
        // to rolling. Both members receive equal and opposite impulses.
        let sliding = relative - normal * normal_speed;
        let speed = sliding.length();
        if speed > 1e-6 {
            let friction = (self.tangent_impulse - sliding / effective(sliding / speed))
                .clamp_length_max(support * 0.63);
            change += friction - self.tangent_impulse;
            self.tangent_impulse = friction;
        }
        // Rough bark offers a finite contact patch. Resist relative rolling
        // and twisting up to the torque that this patch could support.
        let (spin, inertia, width) = if let Some(i) = self.b {
            (
                logs[i].spin,
                bodies[i].inv_inertia,
                0.13 * logs[i].r * logs[self.a].r / (logs[i].r + logs[self.a].r),
            )
        } else {
            (Vec3::ZERO, Mat3::ZERO, 0.19 * logs[self.a].r)
        };
        let relative_spin = logs[self.a].spin - spin;
        let inverse = relative_spin.dot((bodies[self.a].inv_inertia + inertia) * relative_spin);
        let torque = (self.resistance
            - relative_spin * (relative_spin.length_squared() / inverse.max(1e-9)))
        .clamp_length_max(width * support);
        let delta = torque - self.resistance;
        self.resistance = torque;
        let a = &mut logs[self.a];
        bodies[self.a].apply(a, point - bodies[self.a].center, change);
        a.spin += bodies[self.a].inv_inertia * delta;
        if let Some(i) = self.b {
            let b = &mut logs[i];
            bodies[i].apply(b, point - bodies[i].center, -change);
            b.spin -= bodies[i].inv_inertia * delta;
        }
    }
}

fn ground(i: usize, a: &Log, bed: &AshBed, hits: &mut Vec<Collision>, supports: &mut Vec<Contact>) {
    let down = (a.axis * a.axis.y - Vec3::Y).normalize_or_zero();
    let mut best = [Hit {
        gap: SKIN,
        ..Hit::default()
    }; 2];
    for k in 0..=AX {
        let t = (k as f32 / AX as f32 - 0.5) * a.length;
        let p = a.base + a.axis * t + down * a.radius_at(t);
        let gap = p.y - 0.82 * bed.height(p);
        if gap <= SKIN {
            supports.push(Contact {
                column: k,
                below: None,
            });
            let h = &mut best[usize::from(k > AX / 2)];
            if gap < h.gap || (k > AX / 2 && gap == h.gap) {
                *h = Hit {
                    point: p,
                    normal: Vec3::Y,
                    gap,
                };
            }
        }
    }
    for hit in best {
        if hit.gap < SKIN {
            hits.push(Collision::new(i, None, hit));
        }
    }
}

fn pair(i: usize, j: usize, logs: &[Log], hits: &mut Vec<Collision>) {
    let (a, b) = (&logs[i], &logs[j]);
    let p = a.base - b.base;
    let (ha, hb) = (0.5 * a.length, 0.5 * b.length);
    let c = a.axis.dot(b.axis);
    let s2 = (1. - c * c).max(0.);
    let (pa, pb) = (p.dot(a.axis), p.dot(b.axis));
    let (fa, fb) = (a.foot(), b.foot());
    // Flat end cuts separate collinear pieces, including fresh fractures.
    let end_a = pa.abs() - ha - hb * c.abs() - b.radius * s2.sqrt();
    let end_b = pb.abs() - hb - ha * c.abs() - a.radius * s2.sqrt();
    if end_a.max(end_b) > SKIN {
        return;
    }
    let mut best = [Hit {
        gap: SKIN,
        ..Hit::default()
    }; 2];
    let mut sample = |t: f32| {
        let u = (pb + t * c).clamp(-hb, hb);
        let d = p + a.axis * t - b.axis * u;
        let ra = a.radius_at(t) * fa;
        let rb = b.radius_at(u) * fb;
        let distance = d.length();
        let gap = distance - ra - rb;
        if gap >= SKIN || distance < 1e-6 {
            return;
        }
        let normal = d / distance;
        let point = a.base + a.axis * t - normal * (ra + 0.5 * gap);
        let hit = if end_a > gap && end_a >= end_b {
            Hit {
                point,
                normal: a.axis * pa.signum(),
                gap: end_a,
            }
        } else if end_b > gap {
            Hit {
                point,
                normal: b.axis * pb.signum(),
                gap: end_b,
            }
        } else {
            Hit { point, normal, gap }
        };
        let index = usize::from(c.abs() > 0.97 && t > 0.);
        if hit.gap < best[index].gap || (index == 1 && hit.gap == best[index].gap) {
            best[index] = hit;
        }
    };
    // Include the exact closest axis points for skew cylinders, then check
    // the live profile for thicker unburned sections and parallel supports.
    if s2 > 1e-6 {
        sample(((pb * c - pa) / s2).clamp(-ha, ha));
    }
    for k in 0..=AX {
        sample(a.length * (k as f32 / AX as f32 - 0.5));
    }
    for hit in best {
        if hit.gap < SKIN {
            hits.push(Collision::new(i, Some(j), hit));
        }
    }
}

pub(super) fn step(logs: &mut [Log], bed: &AshBed) -> Vec<Vec<Contact>> {
    let mut supports = vec![Vec::new(); logs.len()];
    let mut hits = Vec::new();
    let mut bodies = Vec::new();
    for _ in 0..SUBSTEPS {
        hits.clear();
        bodies.clear();
        for (i, a) in logs.iter_mut().enumerate() {
            a.velocity.y -= G * H;
            bodies.push(Body::new(a));
            supports[i].clear();
            ground(i, a, bed, &mut hits, &mut supports[i]);
        }
        for (i, a) in logs.iter().enumerate() {
            if a.foot() == 0. {
                continue;
            }
            for (j, b) in logs[..i].iter().enumerate() {
                if b.foot() > 0.
                    && (a.base - b.base)
                        .abs()
                        .cmple(bodies[i].extent + bodies[j].extent)
                        .all()
                {
                    pair(i, j, logs, &mut hits);
                }
            }
        }
        for _ in 0..12 {
            for h in &mut hits {
                h.solve(logs, &bodies);
            }
        }
        for h in &hits {
            // Bark and loose ash resist rolling, even without a sliding speed.
            if h.b.is_none() && h.normal_impulse > 0. {
                let a = &mut logs[h.a];
                a.velocity *= 0.984;
                a.spin *= 0.984;
            }
        }
        for (a, body) in logs.iter_mut().zip(&bodies) {
            // Suppress very slow solver creep while a pile is at rest.
            // A shrinking support or a new load wakes it on the next substep.
            if a.velocity.length_squared() < 0.004f32.powi(2)
                && a.spin.length_squared() < 0.04f32.powi(2)
            {
                a.velocity = Vec3::ZERO;
                a.spin = Vec3::ZERO;
            }
            a.integrate(body.center);
        }
    }
    for h in &hits {
        let Some(j) = h.b else {
            continue;
        };
        if h.hit.normal.y.abs() < 0.25 || h.normal_impulse <= 0. {
            continue;
        }
        let (above, below) = if h.hit.normal.y > 0. {
            (h.a, j)
        } else {
            (j, h.a)
        };
        let column = |id: usize| {
            let l = &logs[id];
            let t = (h.hit.point - l.base).dot(l.axis);
            (sat(0.5 + t / l.length) * AX as f32).round() as usize
        };
        supports[above].push(Contact {
            column: column(above),
            below: Some((below, column(below))),
        });
    }
    for (l, s) in logs.iter_mut().zip(&mut supports) {
        l.orient();
        s.sort_unstable_by_key(|c| c.column);
    }
    supports
}

#[cfg(test)]
mod tests {
    use super::*;

    fn add(pile: &mut Pile, x: f32, z: f32, yaw: f32) -> u32 {
        let id = pile.add_log(0.305, 0.);
        assert_ne!(id, 0);
        assert!(pile.move_log(id, x, z, yaw.to_radians()));
        id
    }

    fn run(pile: &mut Pile, ticks: usize) {
        for _ in 0..ticks {
            step(&mut pile.logs, &pile.bed);
            for l in &pile.logs {
                assert!(l.base.is_finite() && l.roll.is_finite() && l.spin.is_finite());
                assert!(l.base.y > 0. && l.base.y < 1.4);
                let flat = l.axis.with_y(0.).normalize();
                for end in [-0.5, 0.5] {
                    let cut = l.base.with_y(0.) + flat * (l.length * end);
                    let side = flat.cross(Vec3::Y) * l.radius;
                    assert!((cut + side).length() <= PIT_RADIUS + 1e-5);
                    assert!((cut - side).length() <= PIT_RADIUS + 1e-5);
                }
            }
        }
    }

    #[test]
    fn parallel_log_rolls_off_a_rounded_support() {
        let mut pile = Pile::stack(vec![]);
        add(&mut pile, 0., 0., 0.);
        add(&mut pile, 0., 0.023, 0.);
        run(&mut pile, 2);
        assert!(pile.logs[1].base.y > 0.09);
        run(&mut pile, 70);
        let l = &pile.logs[1];
        assert!(l.base.y < l.r + 0.002);
        assert!(l.base.z > 0.06 && l.roll.abs() > 0.5);
        assert!(l.velocity.length() < 0.01);
    }

    #[test]
    fn bridge_stays_put_then_tips_when_a_support_is_removed() {
        let mut pile = Pile::stack(vec![]);
        add(&mut pile, -0.105, 0., 90.);
        let right = add(&mut pile, 0.105, 0., 90.);
        add(&mut pile, 0., 0., 0.);
        let top = pile.logs[2].base;
        run(&mut pile, 36);
        assert!(top.distance(pile.logs[2].base) < 0.003);
        assert!(pile.remove_log(right));
        run(&mut pile, 2);
        assert!(pile.logs[1].axis.y < -0.02);
        run(&mut pile, 70);
        assert!(pile.logs[1].base.y < top.y - 0.015);
        assert!(pile.logs[1].velocity.length() < 0.01);
    }

    #[test]
    fn a_tower_of_centered_logs_falls_and_settles() {
        for angle in [0, 137] {
            let mut pile = Pile::stack(vec![]);
            for k in 0..8 {
                add(&mut pile, 0., 0., (k * angle % 180) as f32);
            }
            run(&mut pile, 144);
            let peak = pile.logs.iter().map(|l| l.base.y).fold(0., f32::max);
            assert!(peak < 0.32);
            assert!(pile.logs.iter().all(|l| l.velocity.length() < 0.03));
        }
    }

    #[test]
    fn presets_settle_without_creeping_or_persistent_intersections() {
        for mut pile in [Pile::small(0.18), Pile::new(0.18)] {
            for l in &mut pile.logs {
                l.shrink();
            }
            run(&mut pile, 36);
            let top = pile.logs.last().unwrap().base;
            run(&mut pile, 144);
            assert!(top.with_y(0.).length() < 0.05);
            assert!(top.distance(pile.logs.last().unwrap().base) < 0.01);
            let mut hits = Vec::new();
            for i in 0..pile.logs.len() {
                for j in 0..i {
                    pair(i, j, &pile.logs, &mut hits);
                }
            }
            assert!(hits.iter().all(|h| h.hit.gap > -0.003));
        }
    }
}
