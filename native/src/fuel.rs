// Thermally coupled surface elements. Every element keeps separate dry wood,
// bound water, char, and mineral inventories in initial dry-mass units.
use crate::ash::AshBed;
use crate::flow::*;
use glam::{Vec3, Vec4};
use std::f32::consts::{FRAC_PI_4, PI, TAU};

const AX: usize = 24;
const AZ: usize = 12;
pub const N: usize = AX * AZ;
const YIELD: f32 = 0.22;
const AIR: f32 = 18.;
const MAX_PIECES: usize = 32;
const PIT_RADIUS: f32 = 0.48;

#[derive(Clone, Copy)]
struct Contact {
    column: usize,
    // Index and axial column of the supporting log, or ground.
    below: Option<(usize, usize)>,
}

#[derive(Clone, Copy)]
pub struct Patch {
    pub t: f32,
    pub water: f32,
    pub wood: f32,
    pub charred: f32,
    pub ash: f32,
}
impl Patch {
    fn charcoal(self) -> f32 {
        self.charred / YIELD
    }
    fn glow(self) -> f32 {
        sat((self.t - 360.) / 350.) * sat(self.charcoal() * 4.)
    }
}
pub struct Log {
    pub id: u32,
    pub source: u32,
    pub half: i32,
    pub profile: [f32; AX],
    pub base: Vec3,
    pub axis: Vec3,
    pub roll: f32,
    pub length: f32,
    pub radius: f32,
    pub r: f32,
    pub patches: Vec<Patch>,
    normals: [Vec3; AZ],
    vents: [f32; 2],
}
pub struct Pile {
    pub bed: AshBed,
    pub flammability: f32,
    next_id: u32,
    retired_volume: f32,
    retired_ash: f32,
    pub logs: Vec<Log>,
    pub steam: f32,
    pub embers: f32,
    pub fuel: f32,
    pub peak: f32,
    pub moisture: f32,
    pub ash: f32,
    pub glow_pos: Vec3,
}
fn sat(x: f32) -> f32 {
    x.clamp(0., 1.)
}
impl Log {
    fn new(x: f32, z: f32, yaw: f32, length: f32, r: f32, kindling: bool, wet: f32) -> Self {
        let a = yaw.to_radians();
        let axis = Vec3::new(a.cos(), 0., -a.sin());
        let normals = std::array::from_fn(|k| {
            let th = TAU * (k as f32 + 0.5) / AZ as f32;
            Vec3::Y * th.cos() + axis.cross(Vec3::Y) * th.sin()
        });
        let base = Vec3::new(x, 0., z);
        let patches = (0..N)
            .map(|i| {
                let pt = base
                    + axis * ((i % AX) as f32 / AX as f32 - 0.5) * length
                    + normals[i / AX] * r;
                let core = sat(1.35 - pt.length() * 4.2);
                let w = wet * (0.91 + 0.09 * (pt.z * 18. + pt.x * 11.).sin());
                if kindling && core > 0.23 {
                    Patch {
                        t: 510. + 290. * core,
                        water: 0.,
                        wood: 0.8 - core * 0.28,
                        charred: (0.2 + core * 0.28) * YIELD,
                        ash: 0.,
                    }
                } else {
                    Patch {
                        t: AIR + core * 45.,
                        water: w,
                        wood: 1.,
                        charred: 0.,
                        ash: 0.,
                    }
                }
            })
            .collect();
        Self {
            id: 0,
            source: 0,
            half: 0,
            profile: [r; AX],
            base,
            axis,
            roll: 0.,
            length,
            radius: r,
            r,
            patches,
            normals,
            vents: [0.; 2],
        }
    }
    fn at(&self, i: usize) -> Vec3 {
        self.base + self.axis * (((i % AX) as f32 + 0.5) / AX as f32 - 0.5) * self.length
    }
    pub fn pack(&self, buf: &mut [u8]) {
        for (i, p) in self.patches.iter().enumerate() {
            buf[4 * i] = (p.t * 0.255) as u8;
            buf[4 * i + 1] = (p.wood * 255.) as u8;
            buf[4 * i + 2] = (p.charcoal() * 255.) as u8;
            buf[4 * i + 3] = (p.ash * 255.) as u8;
        }
    }
    fn volume(&self) -> f32 {
        PI * self.radius.powi(2) * self.length
    }

    // Char shrinks and loses strength. Smooth the cross-sections over a
    // few neighbors so an individual hot patch can't make a razor-thin step.
    fn shrink(&mut self) {
        let mut area = [0.; AX];
        for (i, p) in self.patches.iter().enumerate() {
            area[i % AX] += (p.wood + 0.38 * p.charcoal()) / AZ as f32;
        }
        for (x, r) in self.profile.iter_mut().enumerate() {
            let left = area[x.saturating_sub(1)];
            let right = area[(x + 1).min(AX - 1)];
            *r = self.radius * (0.09 + 0.91 * (0.25 * (left + 2. * area[x] + right)).sqrt());
        }
        self.r = self.profile.iter().sum::<f32>() / AX as f32;
    }

    fn radius_at(&self, offset: f32) -> f32 {
        let x = ((0.5 + offset / self.length) * AX as f32 - 0.5).clamp(0., (AX - 1) as f32);
        let k = x as usize;
        self.profile[k] + (self.profile[(k + 1).min(AX - 1)] - self.profile[k]) * x.fract()
    }

    fn foot(&self) -> f32 {
        sat((self.r / self.radius - 0.33) * 10.)
    }

    fn can_split(&self) -> bool {
        self.half == 0 && self.length >= 0.21
    }

    fn half_log(&self, side: i32, id: u32) -> Self {
        let sign = side as f32;
        let mut part = Self::new(0., 0., 0., self.length / 2., self.radius, false, 0.);
        part.id = id;
        part.source = self.source;
        part.half = side;
        // Reuse each original sample twice at half the original volume.
        // No new fuel, heat or moisture appears at the fracture.
        let end = usize::from(side > 0);
        for (i, p) in part.patches.iter_mut().enumerate() {
            *p = self.patches[(i / AX) * AX + end * (AX / 2) + (i % AX) / 2];
        }
        part.vents[end] = self.vents[end];
        part.shrink();
        // Ease the two charred faces apart and let gravity take over.
        part.base = self.base + self.axis * (sign * (self.length * 0.25 + self.r * 0.14));
        part.axis = glam::Quat::from_rotation_y(sign * 0.085) * self.axis;
        part.roll = self.roll;
        part.orient();
        part
    }

    fn orient(&mut self) {
        let side = self.axis.cross(Vec3::Y).normalize();
        let up = side.cross(self.axis);
        self.normals = std::array::from_fn(|k| {
            let th = self.roll + TAU * (k as f32 + 0.5) / AZ as f32;
            up * th.cos() + side * th.sin()
        });
    }

    // Minimize center height over pitch, constrained by the ash bed and
    // the current radii of the logs below. Track which samples carry load.
    fn rest(&mut self, below: &[Log], bed: &AshBed) -> Vec<Contact> {
        let flat = (self.axis * Vec3::new(1., 0., 1.)).normalize();
        let mut floors = [0.; AX + 1];
        let mut supports = [None; AX + 1];
        let length = self.length;
        let span = |k: usize| (k as f32 / AX as f32 - 0.5) * length;
        for (k, h) in floors.iter_mut().enumerate() {
            let point = self.base + flat * span(k);
            let r = self.radius_at(span(k));
            *h = r + 0.001 + bed.height(point) * 0.82;
            for (j, b) in below.iter().enumerate() {
                let u = b.axis * Vec3::new(1., 0., 1.);
                let t = (point - b.base).dot(u) / u.length_squared();
                // Flat cuts do not form rounded supports beyond their ends.
                // This lets the two halves of a break fall side by side.
                if t.abs() > b.length * 0.5 + flat.cross(u.normalize()).length() * r {
                    continue;
                }
                let t = t.clamp(-b.length * 0.5, b.length * 0.5);
                let q = b.base + b.axis * t;
                let d = point - q;
                let dy2 = ((r + b.radius_at(t)) * 0.973).powi(2) - d.x * d.x - d.z * d.z;
                if dy2 > 0. {
                    let top = r + (q.y + dy2.sqrt() - r) * b.foot() * self.foot();
                    if top > *h {
                        *h = top;
                        supports[k] =
                            Some((j, ((0.5 + t / b.length) * AX as f32).round() as usize));
                    }
                }
            }
        }
        let height_at = |slope: f32| {
            floors
                .iter()
                .enumerate()
                .map(|(i, y)| y - span(i) * slope)
                .fold(0., f32::max)
                + slope.abs() * 0.003
        };
        let (mut lo, mut hi) = (-0.38, 0.38);
        for _ in 0..22 {
            let left = (2. * lo + hi) / 3.;
            let right = (lo + 2. * hi) / 3.;
            if height_at(left) < height_at(right) {
                hi = right;
            } else {
                lo = left;
            }
        }
        let mut angle = (lo + hi) * 0.5;
        if self.base.y == 0. {
            self.base.y = height_at(angle);
        } else {
            angle = self.axis.y + ((angle - self.axis.y) * 0.13).clamp(-0.015, 0.015);
            self.base.y += ((height_at(angle) - self.base.y) * 0.20).clamp(-0.009, 0.003);
        }
        self.axis = flat * (1. - angle * angle).sqrt() + Vec3::Y * angle;
        self.orient();
        floors
            .iter()
            .enumerate()
            .filter_map(|(k, y)| {
                (self.base.y + span(k) * angle <= y + 0.002).then_some(Contact {
                    column: k,
                    below: supports[k],
                })
            })
            .collect()
    }
}
impl Pile {
    pub fn new(wet: f32) -> Self {
        let logs = vec![
            Log::new(-0.208, 0.035, 73., 0.76, 0.078, false, wet * 0.68),
            Log::new(0.184, -0.025, 97., 0.74, 0.069, false, wet),
            Log::new(-0.067, 0.01, 84., 0.49, 0.036, true, 0.04),
            Log::new(0.044, -0.006, 95., 0.58, 0.045, true, 0.04),
            Log::new(-0.025, 0.064, 15., 0.31, 0.032, true, 0.028),
            Log::new(0.012, -0.092, -21., 0.32, 0.028, true, 0.028),
            Log::new(0.048, -0.169, -19., 0.792, 0.084, false, wet * 0.83),
            Log::new(-0.035, 0.155, 9., 0.84, 0.062, false, wet * 0.39),
            Log::new(-0.088, -0.062, 38., 0.675, 0.053, false, wet * 1.15),
        ];
        Self::stack(logs)
    }

    pub fn small(wet: f32) -> Self {
        Self::stack(vec![
            Log::new(-0.097, 0.008, 82., 0.312, 0.038, false, wet * 0.68),
            Log::new(0.094, -0.006, 96., 0.298, 0.036, false, wet),
            Log::new(-0.026, 0.005, 86., 0.215, 0.021, true, 0.04),
            Log::new(0.023, -0.006, 94., 0.223, 0.022, true, 0.04),
            Log::new(-0.012, 0.036, 12., 0.155, 0.018, true, 0.028),
            Log::new(0.004, -0.046, -15., 0.149, 0.018, true, 0.028),
            Log::new(0.017, -0.080, -12., 0.311, 0.038, false, wet * 0.83),
            Log::new(-0.009, 0.073, 8., 0.305, 0.034, false, wet * 0.39),
            Log::new(-0.025, -0.018, 46., 0.283, 0.029, false, wet * 1.15),
        ])
    }

    fn stack(mut logs: Vec<Log>) -> Self {
        for (i, l) in logs.iter_mut().enumerate() {
            l.id = i as u32 + 1;
            l.source = l.id;
        }
        Self {
            bed: AshBed::new(),
            flammability: 1.,
            retired_volume: 0.,
            retired_ash: 0.,
            next_id: logs.len() as u32 + 1,
            logs,
            steam: 0.,
            embers: 0.,
            fuel: 0.,
            peak: AIR,
            moisture: 0.,
            ash: 0.,
            glow_pos: Vec3::ZERO,
        }
    }

    pub fn add_log(&mut self, length: f32, wet: f32) -> u32 {
        let length = length.clamp(0.1524, 0.762);
        let radius = 0.022 + 0.058 * length;
        self.place(length, radius, false, wet.clamp(0., 0.6))
    }

    pub fn add_kindling(&mut self) -> u32 {
        self.place(0.19, 0.022, true, 0.)
    }

    fn place(&mut self, length: f32, radius: f32, kindling: bool, wet: f32) -> u32 {
        let yaw = (self.next_id * 137 % 180) as f32;
        let mut l = Log::new(0., 0., yaw, length, radius, kindling, wet);
        // Keep space for every load-bearing member to fracture once.
        let reserved = self
            .logs
            .iter()
            .chain([&l])
            .map(|b| 1 + usize::from(b.can_split()))
            .sum::<usize>();
        if reserved > MAX_PIECES {
            return 0;
        }
        l.rest(&self.logs, &self.bed);
        if l.base.y > 1.29 {
            return 0;
        }
        l.id = self.next_id;
        l.source = l.id;
        if !kindling {
            for p in &mut l.patches {
                p.t = AIR;
            }
        }
        self.next_id += 1;
        self.logs.push(l);
        self.next_id - 1
    }

    pub fn move_log(&mut self, id: u32, x: f32, z: f32, yaw: f32) -> bool {
        let Some(index) = self.logs.iter().position(|l| l.id == id) else {
            return false;
        };
        // Picking a log up and setting it down makes it the topmost piece.
        let mut l = self.logs.remove(index);
        let (base, axis) = (l.base, l.axis);
        l.axis = Vec3::new(yaw.cos(), 0., -yaw.sin());
        // Limit translation by the farthest corner of the projected log.
        // A long piece still has room to slide sideways inside the ring.
        let target = Vec3::new(x, 0., z);
        let direction = target.normalize_or_zero();
        let half = 0.5 * l.length;
        let span = half * direction.dot(l.axis).abs() + l.radius * direction.cross(l.axis).length();
        let limit =
            (span * span + PIT_RADIUS.powi(2) - half * half - l.radius.powi(2)).sqrt() - span;
        l.base = target.clamp_length_max(limit);
        l.rest(&self.logs, &self.bed);
        if l.base.y > 1.29 {
            l.base = base;
            l.axis = axis;
            l.orient();
            self.logs.insert(index, l);
            return false;
        }
        self.logs.push(l);
        true
    }

    pub fn remove_log(&mut self, id: u32) -> bool {
        let Some(index) = self.logs.iter().position(|l| l.id == id) else {
            return false;
        };
        self.logs.remove(index);
        true
    }

    fn contacts(&mut self) -> Vec<Vec<Contact>> {
        (0..self.logs.len())
            .map(|n| {
                let (below, rest) = self.logs.split_at_mut(n);
                rest[0].rest(below, &self.bed)
            })
            .collect()
    }

    // Pass the weight of the upper pieces down through actual contacts.
    // Compare bending moment at midspan with the remaining section modulus.
    fn fracture(&mut self, contacts: &[Vec<Contact>]) {
        let mut loads = vec![[0.; AX + 1]; self.logs.len()];
        for n in (0..self.logs.len()).rev() {
            let l = &self.logs[n];
            let supports = &contacts[n];
            if supports.is_empty() || l.foot() == 0. {
                continue;
            }
            let patch_weight = l.volume() * 510. * 9.81 / N as f32;
            let mut core_wood = 0.;
            let mut core_char = 0.;
            for (i, p) in l.patches.iter().enumerate() {
                let x = i % AX;
                let f = patch_weight * (p.wood + p.water + p.charred);
                loads[n][x] += f * 0.5;
                loads[n][x + 1] += f * 0.5;
                if (AX / 2 - 2..AX / 2 + 2).contains(&x) {
                    core_wood += p.wood / (4 * AZ) as f32;
                    core_char += p.charcoal() / (4 * AZ) as f32;
                }
            }
            let mut moment = 0.;
            let distance = |k: usize| k.abs_diff(AX / 2) as f32 * l.length / AX as f32;
            for k in 0..=AX {
                // Interpolate reactions between adjacent supports. A log
                // resting along its entire length sees no bending stress.
                let pivot = supports.partition_point(|c| c.column < k);
                let a = supports[pivot.saturating_sub(1)];
                let b = supports[pivot.min(supports.len() - 1)];
                let w = sat((k as f32 - a.column as f32) / (b.column - a.column).max(1) as f32);
                let force = loads[n][k];
                for (contact, share) in [(a, force * (1. - w)), (b, force * w)] {
                    moment += share * (distance(contact.column) - distance(k)) * 0.5;
                    if let Some((j, x)) = contact.below {
                        loads[j][x] += share;
                    }
                }
            }
            // Approximate effective strength in Pa. A charred center has
            // very little tensile strength, even if the ends remain intact.
            let strength = 1.5e6 * core_wood.powi(2) + 5500. * core_char;
            let capacity = FRAC_PI_4 * l.radius_at(0.).powi(3) * strength;
            if l.can_split() && moment.abs() > capacity.max(0.0005) {
                let left = l.half_log(-1, self.next_id);
                let right = l.half_log(1, self.next_id + 1);
                self.next_id += 2;
                self.logs.splice(n..=n, [left, right]);
            }
        }
    }

    pub fn settle(&mut self, flow: &mut Flow) {
        self.contacts();
        self.mask(flow);
        self.summarize();
    }

    // Recompute from the live pieces, including after paused edits. Weight
    // by original volume so snapping a log doesn't change the percentage.
    fn summarize(&mut self) {
        self.peak = AIR;
        self.moisture = 0.;
        self.ash = self.retired_ash;
        self.embers = 0.;
        self.glow_pos = Vec3::ZERO;
        let mut volume = 0.;
        for l in &self.logs {
            volume += l.volume();
            let mut spent = 0.;
            for (i, p) in l.patches.iter().enumerate() {
                self.peak = self.peak.max(p.t);
                self.moisture += p.water * (l.volume() / N as f32);
                spent += p.ash;
                let r = l.profile[i % AX];
                let glow = p.glow() * TAU * r * l.length / N as f32;
                self.embers += glow;
                self.glow_pos += (l.at(i) + l.normals[i / AX] * r) * glow;
            }
            self.ash += spent * (l.volume() / N as f32);
        }
        self.glow_pos /= self.embers.max(0.00001);
        self.moisture /= volume.max(1e-8);
        self.ash = sat(self.ash / (self.retired_volume + volume).max(1e-8));
    }

    fn mask(&self, flow: &mut Flow) {
        flow.solid.fill(false);
        flow.distance.fill(1.);
        for z in 0..D {
            flow.solid[z * SL..z * SL + W].fill(true);
            // A deep bed displaces the air beneath its surface.
            for x in 1..W - 1 {
                let mut i = z * SL + W + x;
                let depth = self.bed.height(pos(i));
                while pos(i).y < depth {
                    flow.solid[i] = true;
                    flow.gas[i] = Gas::default();
                    i += W;
                }
            }
        }
        for l in &self.logs {
            if l.foot() == 0. {
                continue;
            }
            let ext = l.length * 0.5 * l.axis.abs() + Vec3::splat(l.radius + 0.14);
            let lo = cell(l.base - ext);
            let hi = cell(l.base + ext);
            for z in lo / SL..=hi / SL {
                for y in lo / W % H..=hi / W % H {
                    for x in lo % W..=hi % W {
                        let i = z * SL + y * W + x;
                        let dp = pos(i) - l.base;
                        let u = dp.dot(l.axis);
                        let axial = u.abs() - l.length * 0.5;
                        let radial = (dp - l.axis * u).length() - l.radius_at(u) * l.foot();
                        let distance = (axial.max(0.).powi(2) + radial.max(0.).powi(2)).sqrt();
                        flow.distance[i] = flow.distance[i].min(distance / 0.14);
                        if axial <= 0. && radial <= 0. {
                            flow.solid[i] = true;
                            flow.gas[i] = Gas::default();
                        }
                    }
                }
            }
        }
    }
    pub fn advance(&mut self, flow: &mut Flow, speed: f32) {
        let contacts = self.contacts();
        self.fracture(&contacts);
        self.mask(flow);
        // Approximate view factors to four radiant segments per log.
        let mut sources = Vec::new();
        for (j, l) in self.logs.iter().enumerate() {
            for k in 0..4 {
                let mut flux = 0.;
                for a in 0..AZ {
                    for x in k * 6..k * 6 + 6 {
                        let p = l.patches[a * AX + x];
                        flux += 5.1e-8 * ((p.t + 273.).powi(4) - 291f32.powi(4));
                    }
                }
                if flux > 1000. {
                    let r = l.profile[k * 6 + 3];
                    sources.push((j, l.at(k * 6 + 3), r, flux * (r * l.length / 144.)));
                }
            }
        }
        let mut releases = Vec::with_capacity(N * self.logs.len());
        self.steam = 0.;
        self.fuel = 0.;
        let dt = speed * DT;
        let ambient = sat(flow.oxygen).sqrt();
        let reactivity = self.flammability.clamp(0.25, 2.);
        let ignition = 265. - (reactivity - 1.) * 85.;
        for (j, l) in self.logs.iter_mut().enumerate() {
            let old = l.patches.clone();
            let patch_volume = l.volume() / N as f32;
            let mut vent_source = [0.; 2];
            let mut fresh_end = [0.; 2];
            let mut end_temp = [0.; 2];
            for i in 0..N {
                let mut p = old[i];
                let n = l.normals[i / AX];
                let radius = l.profile[i % AX];
                let area = TAU * radius * l.length / N as f32;
                let pt = l.at(i) + n * radius;
                let idx = cell(pt + n * 0.019);
                let q = flow.gas[idx].q;
                let o2 = (flow.oxygen - q.w).max(0.);
                let mut radiation = 0.;
                for &(b, center, r, flux) in &sources {
                    if b == j {
                        continue;
                    }
                    let d = center - pt;
                    let d2 = d.length_squared() + r * r;
                    radiation += flux * n.dot(d).max(0.) / (d2 * d2.sqrt());
                }
                let around = old[(i + AX) % N].t + old[(i + N - AX) % N].t;
                let along = old[if i % AX == 0 { i } else { i - 1 }].t
                    + old[if i % AX == AX - 1 { i } else { i + 1 }].t;
                let conduction = (around - 2. * p.t) * 85. + (along - 2. * p.t) * 152.;
                let gas_t = q.x * 1000. + AIR;
                let loss = 5.1e-8 * ((p.t + 273.).powi(4) - 291f32.powi(4));
                let conv = (gas_t - p.t) * (20. + 78. * q.x + 8. * flow.wind.abs());
                let incoming = radiation.min(44000.) * (0.4 + 0.6 * ambient)
                    + conv
                    + conduction
                    + 23000. * q.x * q.x
                    - loss;
                let thickness = l.radius / 0.06;
                // Surface kinetics are temperature and oxygen limited. Char can
                // keep oxidizing after the volatile fraction has run out.
                let pyro = (dt * 0.0086 * reactivity / thickness
                    * sat((p.t - ignition) / 290.)
                    * sat(p.wood * 12.)
                    * sat(1. - p.water * 40.))
                .min(p.wood);
                let oxid = (dt * 0.00132 / thickness
                    * sat((p.t - 305.) / 185.)
                    * sat(p.charcoal() * 9.)
                    * (o2.sqrt())
                    * (1. - 0.62 * p.wood))
                    .min(p.charred);
                let mut energy = incoming * dt + thickness * (oxid * 39e6 - pyro * 1.2e6);
                let cap = 2550. * (0.71 + 0.29 * thickness) * (1. + 2.3 * p.water);
                let evap = (((p.t - 98.) * cap + energy).max(0.) / (2.26e6 * thickness * 1.8))
                    .min(p.water);
                energy -= evap * 2.26e6 * thickness * 1.8;
                p.t = (p.t + energy / cap).clamp(AIR, 945.);
                p.water -= evap;
                p.wood -= pyro;
                p.charred += YIELD * pyro - oxid;
                p.ash = sat(p.ash + oxid / YIELD);
                l.patches[i] = p;

                if oxid > 0. {
                    self.bed.deposit(pt, patch_volume * oxid / YIELD, p.glow());
                }
                let vol = pyro / dt * thickness / 0.0086;
                self.fuel += vol * area;
                self.steam += evap / dt * area;
                if !flow.solid[idx] && p.t > 68. {
                    // Convert flux per surface area to grid sources. Keep gas
                    // time at 1x while accelerating solid evolution for viewing.
                    let flux = area / (DX * DX) * DT;
                    let heat = ambient
                        * (sat((p.t - 150.) / 430.) * 4.2 * sat((p.wood + p.charcoal()) * 5.)
                            + vol * 7.);
                    let soot = evap / dt * thickness * 94. + vol * (0.18 + 0.77 * (1. - sat(o2)));
                    // A fraction of the vapour and pyrolysis products travels
                    // along the grain. A nearer cut is a shorter escape path.
                    let u = ((i % AX) as f32 + 0.5) / AX as f32;
                    let through = soot * 0.39;
                    vent_source[0] += through * (1. - u) * flux;
                    vent_source[1] += through * u * flux;
                    let soot = soot - through;
                    releases.push((
                        idx,
                        Vec4::new(heat, vol * 12., soot, oxid / dt * 350.) * flux,
                    ));
                }
            }
            for end in 0..2 {
                for a in 0..AZ {
                    let p = l.patches[a * AX + end * (AX - 1)];
                    fresh_end[end] += p.wood / AZ as f32;
                    end_temp[end] += p.t / AZ as f32;
                }
                // A short reservoir damps individual evaporation bursts.
                // Hot, burned-through ends release little visible condensate.
                l.vents[end] += 0.075 * (vent_source[end] - l.vents[end]);
                let mist = l.vents[end] * fresh_end[end] * sat((420. - end_temp[end]) / 285.);
                if mist < 0.0001 {
                    continue;
                }
                let direction = l.axis * (2. * end as f32 - 1.);
                let cut = l.base + direction * (l.length * 0.5 + 0.023);
                for channel in 0..3 {
                    let normal = l.normals[(j * 7 + end * 5 + channel * 4) % AZ];
                    let index = cell(cut + normal * (l.r * 0.53));
                    if flow.solid[index] {
                        continue;
                    }
                    let parcel = &mut flow.gas[index];
                    let amount = (mist / 3.).min(0.23);
                    parcel.q.x += amount * (0.24 - parcel.q.x).max(0.);
                    parcel.q.z += amount;
                    let jet = direction * 0.26 + Vec3::Y * 0.23;
                    parcel.v += (jet - parcel.v.truncate()).extend(0.) * sat(amount * 3.);
                }
            }
            l.shrink();
        }
        self.bed.advance(dt);
        // Let powder persist in the bed without keeping spent cylinders,
        // textures and heat solvers around for the rest of the session.
        self.logs.retain(|l| {
            if l.foot() == 0. && l.patches.iter().all(|p| p.t < 230.) {
                self.retired_volume += l.volume();
                self.retired_ash +=
                    l.patches.iter().map(|p| p.ash).sum::<f32>() * (l.volume() / N as f32);
                false
            } else {
                true
            }
        });
        self.summarize();
        for (i, dq) in releases {
            let a = &mut flow.gas[i];
            a.q = (a.q + dq).min(Vec4::new(1.25, 1.7, 1.2, flow.oxygen));
        }
    }
}
