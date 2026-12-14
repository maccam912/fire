// Collocated Eulerian grid. Velocity in m/s, thermal excess in 1000 K.
// Species channels are normalized concentrations, not stoichiometric masses.
use glam::{Vec3, Vec4};
use std::mem::swap;
pub const W: usize = 56;
pub const H: usize = 56;
pub const D: usize = 48;
pub const DX: f32 = 0.03125;
pub const DT: f32 = 1. / 36.;
pub const SL: usize = W * H;
pub const COUNT: usize = SL * D;
pub const ORIGIN: Vec3 = Vec3::new(-0.875, -DX, -0.75);

#[inline]
pub fn pos(i: usize) -> Vec3 {
    ORIGIN
        + DX * (Vec3::new((i % W) as f32, ((i / W) % H) as f32, (i / SL) as f32) + Vec3::splat(0.5))
}
#[inline]
pub fn cell(v: Vec3) -> usize {
    let p = ((v - ORIGIN) / DX).clamp(
        Vec3::ONE,
        Vec3::new((W - 2) as f32, (H - 2) as f32, (D - 2) as f32),
    );
    (p.z as usize * H + p.y as usize) * W + p.x as usize
}
#[derive(Clone, Copy, Default)]
pub struct Gas {
    pub v: Vec4, // xyz velocity and a short-lived combustion tracer
    pub q: Vec4, // temperature, fuel, smoke (including condensed vapour), oxygen deficit
}
impl Gas {
    // The plume shader locates the glowing layer where hot wood gas meets
    // fresh air using heat, remaining fuel and consumed oxygen together.
    pub fn flame_mixture(&self) -> f32 {
        self.q.x * 0.58 + (self.q.y + self.q.w) * 0.42
    }
}
pub struct Flow {
    pub gas: Vec<Gas>,
    next: Vec<Gas>,
    pub solid: Vec<bool>,
    pub distance: Vec<f32>,
    curl: Vec<Vec4>,
    p: Vec<f32>,
    tmp: Vec<f32>,
    div: Vec<f32>,
    rng: u32,
    pub t: f32,
    pub wind: f32,
    // Ambient oxygen in multiples of ordinary air. q.w is the local deficit
    // in the same units, so inflow at the open boundaries has zero deficit.
    pub oxygen: f32,
    pub light: f32,
    pub center: Vec3,
}
#[inline]
fn interp(a: Gas, b: Gas, t: f32) -> Gas {
    Gas {
        v: a.v + (b.v - a.v) * t,
        q: a.q + (b.q - a.q) * t,
    }
}
#[inline]
fn trilerp(f: &[Gas], solid: &[bool], p: Vec3, here: usize) -> Gas {
    let p = p.clamp(
        Vec3::ZERO,
        Vec3::new(W as f32 - 1.001, H as f32 - 1.001, D as f32 - 1.001),
    );
    let i = ((p.z as usize) * H + p.y as usize) * W + p.x as usize;
    let d = p - p.floor();
    // An empty gas record inside wood would sample as fresh air. Extend
    // the local gas across a closed face instead, including at the ground.
    let read = |k: usize| if solid[k] { f[here] } else { f[k] };
    let xy = |k| {
        interp(
            interp(read(k), read(k + 1), d.x),
            interp(read(k + W), read(k + W + 1), d.x),
            d.y,
        )
    };
    interp(xy(i), xy(i + SL), d.z)
}

// Species are relative concentrations. This coefficient relates one unit
// of wood gas to its oxygen demand in units of ordinary air.
const AIR_DEMAND: f32 = 0.4;

#[inline]
fn react(a: &mut Gas, oxygen: f32) {
    let h = a.q.x;
    let f = a.q.y;
    let air = (oxygen - a.q.w).max(0.);
    // Oxygen arrives by transport from the open boundaries. Allow a hot,
    // fuel-rich pocket to travel before igniting where it meets fresh air.
    let ignition = ((h - 0.32) * 5.5).clamp(0., 1.);
    let mixed = f.min(air / AIR_DEMAND);
    let burn = (mixed * DT * 13. * oxygen.sqrt())
        .min(0.16 * oxygen)
        .min(mixed)
        * ignition
        * ((air - 0.05) / 0.29).clamp(0., 1.);
    a.q.w = (a.q.w + burn * AIR_DEMAND).min(oxygen);
    let unburnt = f - burn;
    let starved = (1. - air * 1.8).clamp(0., 1.);
    let smoke = unburnt * (0.004 + 0.039 * starved);
    a.q.y = (unburnt - smoke) * 0.995;
    a.q.x = (h * (0.974 - 0.032 * h) + burn * 1.7).min(1.75);
    a.q.z = (a.q.z * (0.977 - 0.045 * h * (1. - starved))
        + burn * (0.011 + 0.08 * starved)
        + smoke * 0.28)
        .min(3.);
    // A tracer carried into a depleted pocket must stop lighting the wood
    // and the plume together, even though the gas there may still be hot.
    let flame = ((air - 0.065) / 0.255).clamp(0., 1.);
    a.v.w = (a.v.w * 0.695 + burn * 3.4) * flame;
}
macro_rules! interior {
    ($i:ident, $body:block) => {
        for z in 1..D - 1 {
            for y in 1..H - 1 {
                for x in 1..W - 1 {
                    let $i = z * SL + y * W + x;
                    $body
                }
            }
        }
    };
}
fn rand(r: &mut u32) -> f32 {
    *r ^= *r << 13;
    *r ^= *r >> 17;
    *r ^= *r << 5;
    *r as f32 * (2. / u32::MAX as f32) - 1.
}
impl Flow {
    pub fn new() -> Self {
        Self {
            gas: vec![Gas::default(); COUNT],
            next: vec![Gas::default(); COUNT],
            solid: vec![false; COUNT],
            distance: vec![1.; COUNT],
            curl: vec![Vec4::ZERO; COUNT],
            p: vec![0.; COUNT],
            tmp: vec![0.; COUNT],
            div: vec![0.; COUNT],
            t: 0.,
            wind: 0.,
            oxygen: 1.,
            light: 0.,
            center: Vec3::ZERO,
            rng: 320973,
        }
    }

    pub fn advance(&mut self, wind: f32) {
        self.t += DT;
        let gust = 1.0 + 0.21 * (self.t * 2.3).sin() + 0.12 * (self.t * 4.91).cos();
        self.wind += (wind * gust - self.wind) * 0.16;
        let breeze = Vec4::new(self.wind, 0., 0.09 * (self.t * 2.1).sin(), 0.);
        // Damp fast columns more than drifting smoke. Ease this extra drag
        // as a breeze ventilates the fire, up to a wind speed of 2 m/s.
        let extra_drag = 0.20 - 0.10 * self.wind.abs().min(2.);
        let old = &self.gas;
        let oxygen = self.oxygen;
        let out = &mut self.next;
        let mut power = 0.;
        let mut centroid = Vec3::ZERO;
        interior!(i, {
            if self.solid[i] {
                out[i] = Gas::default();
                continue;
            }
            let at = pos(i);
            let g = (at - ORIGIN) / DX - 0.5;
            let back = old[i].v.truncate() * (DT / DX);
            // A gust can cross several cells in one tick. Stop on the near
            // side of a log, including high stacks built by hand.
            let mut sample = g - back;
            let span = back.abs().max_element();
            if span > 1.0 {
                let steps = span.ceil() as i32;
                let stride = back / steps as f32;
                for k in 1..steps {
                    if self.solid[cell(at - stride * (DX * k as f32))] {
                        sample = g - stride * (k - 1) as f32;
                        break;
                    }
                }
            }
            let mut a = trilerp(old, &self.solid, sample, i);
            react(&mut a, oxygen);
            let h = a.q.x;
            let luminous = a.v.w * h;
            centroid += at * luminous;
            power += luminous;
            let mix = 0.05 + (at.y * 0.08).min(0.1);
            a.v.x += (breeze.x * (at.y * 3. + 0.12).min(1.) - a.v.x) * mix;
            a.v.z += (breeze.z - a.v.z) * mix;
            // Buoyancy, drag, and small disturbances from expanding combustion gases.
            let lifted = self.distance[i] * ((at.y - 0.22) * 3.6).clamp(0., 1.);
            let jitter = (a.v.w * 0.19 + 0.035 * h).min(0.24) * self.distance[i];
            a.v.x += jitter * rand(&mut self.rng);
            a.v.z += jitter * rand(&mut self.rng);
            a.v.y = (a.v.y
                + DT * (h * (6.5 - 1.9 * lifted) + a.q.z * 0.48)
                + jitter * rand(&mut self.rng))
                * (0.89 - extra_drag * a.v.y.abs().min(1.));
            out[i] = a;
        });
        self.light = power;
        self.center = centroid / power.max(0.0001);

        let curl = &mut self.curl;
        // Mix gas species across open faces in pairs. A breeze increases
        // exchange but cannot supply oxygen to a completely sealed pocket.
        // Mix faster in the narrow gaps around wood, where the grid misses
        // small eddies. Even at full wind six open faces exchange < 100%.
        let exchange = 0.035 + 0.011 * self.wind.abs().min(4.);
        interior!(i, {
            let gas = out[i].q;
            let mut delta = Vec4::ZERO;
            if !self.solid[i] {
                for j in [i - 1, i + 1, i - W, i + W, i - SL, i + SL] {
                    if !self.solid[j] {
                        let near = 1. - self.distance[i].min(self.distance[j]);
                        delta += (out[j].q - gas) * (exchange + 0.084 * near);
                    }
                }
            }
            self.gas[i].q = gas + delta;
            let x = out[i + 1].v - out[i - 1].v;
            let y = out[i + W].v - out[i - W].v;
            let z = out[i + SL].v - out[i - SL].v;
            let w = Vec3::new(y.z - z.y, z.x - x.z, x.y - y.x) * 0.5;
            curl[i] = w.extend(w.length());
        });
        // Vorticity confinement restores some of the roll lost to interpolation.
        interior!(i, {
            if self.solid[i] {
                continue;
            }
            out[i].q = self.gas[i].q;
            let grad = Vec3::new(
                curl[i + 1].w - curl[i - 1].w,
                curl[i + W].w - curl[i - W].w,
                curl[i + SL].w - curl[i - SL].w,
            );
            let force = grad.cross(curl[i].truncate())
                * ((0.05 + 0.42 * self.distance[i]) / (grad.length() + 0.001));
            out[i].v += force.extend(0.);
        });
        // Project towards a divergence-free flow. Closed log and ground faces,
        // open sides and top. Reuse the preceding pressure as an initial guess.
        let s = &self.solid;
        interior!(i, {
            self.div[i] = -0.5
                * (out[i + 1].v.x - out[i - 1].v.x + out[i + W].v.y - out[i - W].v.y
                    + out[i + SL].v.z
                    - out[i - SL].v.z);
        });
        for _ in 0..6 {
            let p = &self.p;
            interior!(i, {
                self.tmp[i] = if s[i] {
                    0.
                } else {
                    (self.div[i]
                        + p[i - 1]
                        + p[i + 1]
                        + p[i + W]
                        + p[i - W]
                        + p[i + SL]
                        + p[i - SL])
                        * (1. / 6.)
                };
            });
            swap(&mut self.tmp, &mut self.p);
        }
        let p = &self.p;
        interior!(i, {
            if s[i] {
                continue;
            }
            let v = &mut out[i].v;
            *v -= 0.5
                * Vec4::new(
                    p[i + 1] - p[i - 1],
                    p[i + W] - p[i - W],
                    p[i + SL] - p[i - SL],
                    0.,
                );
            if s[i - 1] && v.x < 0. || s[i + 1] && v.x > 0. {
                v.x = 0.;
            }
            if s[i - W] && v.y < 0. || s[i + W] && v.y > 0. {
                v.y = 0.;
            }
            if s[i - SL] && v.z < 0. || s[i + SL] && v.z > 0. {
                v.z = 0.;
            }
            let limit = Vec4::new(8., 3.55, 3.55, 3.55);
            *v = v.clamp(-limit, limit);
        });
        swap(&mut self.gas, &mut self.next);
    }
    // Store the 48 Z slices in a single 8 by 6 atlas so the renderer can
    // update one texture per tick even on mobile backends.
    pub fn pack(&self, buf: &mut [u8]) {
        for i in 0..COUNT {
            let j = ((i / SL / 8 * H + i / W % H) * W * 8 + (i / SL % 8) * W + i % W) * 4;
            let a = self.gas[i];
            buf[j] = (a.flame_mixture() * 155.) as u8;
            buf[j + 1] = (a.v.w * 230.) as u8;
            buf[j + 2] = (a.q.z * 200.) as u8;
            buf[j + 3] = if self.solid[i] {
                0
            } else {
                (46. + 209. * self.distance[i]) as u8
            };
        }
    }
}

// A small periodic turbulence lookup for shading below the gas grid spacing.
// Neither heat nor fuel is generated here.
pub fn noise_tile(bytes: &mut [u8]) {
    let mut rng = 1268;
    for res in [8usize, 16, 32, 64] {
        let values = (0..res * res * res)
            .map(|_| {
                Vec4::new(
                    rand(&mut rng),
                    rand(&mut rng),
                    rand(&mut rng),
                    rand(&mut rng),
                )
            })
            .collect::<Vec<_>>();
        for z in 0..64 {
            for y in 0..64 {
                for x in 0..64 {
                    let i = ((z * 64 + y) * 64 + x) * 4;
                    let p = Vec3::new(x as f32, y as f32, z as f32) * (res as f32 / 64.);
                    let v = p.as_uvec3();
                    let d = p - p.floor();
                    let d = d * d * (3. - 2. * d);
                    let value = |dx: usize, dy: usize, dz: usize| {
                        values[(((v.z as usize + dz) % res * res + (v.y as usize + dy) % res)
                            * res)
                            + (v.x as usize + dx) % res]
                    };
                    let row = |j, k| value(0, j, k).lerp(value(1, j, k), d.x);
                    let xy = |k| row(0, k).lerp(row(1, k), d.y);
                    let noise = xy(0).lerp(xy(1), d.z) * (650. / res as f32);
                    for c in 0..4 {
                        let base = if res == 8 { 128. } else { bytes[i + c] as f32 };
                        bytes[i + c] = (base + noise[c]) as u8;
                    }
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn starved_gas_smokes_then_reignites_on_mixing() {
        let mut rich = Gas {
            q: Vec4::new(0.8, 0.55, 0., 1.),
            v: Vec4::W,
        };
        let mut open = rich;
        open.q.w = 0.;
        react(&mut rich, 1.);
        react(&mut open, 1.);
        assert_eq!(rich.v.w, 0., "Residual tracer lit an oxygen-free parcel");
        assert!(rich.q.y > open.q.y && rich.q.z > open.q.z);
        assert_eq!(rich.q.w, 1.);
        // Equal parts cool air and hot gas. The entrained oxygen lets some
        // remaining wood gas burn while the mixture is above ignition.
        let mut mixed = interp(rich, Gas::default(), 0.5);
        react(&mut mixed, 1.);
        assert!(mixed.v.w > 0. && mixed.q.w > 0.5);
    }

    #[test]
    fn wind_cannot_refresh_a_sealed_cell_through_wood() {
        let mut flow = Flow::new();
        let i = cell(Vec3::new(0., 0.2, 0.));
        for j in [i - 1, i + 1, i - W, i + W, i - SL, i + SL] {
            flow.solid[j] = true;
        }
        flow.gas[i].q = Vec4::new(0.8, 0.55, 0., 1.);
        flow.gas[i].v = Vec4::X * (0.6 * DX / DT);
        for _ in 0..8 {
            flow.advance(4.);
            assert_eq!(flow.gas[i].q.w, 1.);
            assert_eq!(flow.gas[i].v.w, 0.);
        }
        assert!(flow.gas[i].q.z > 0.);
    }

    #[test]
    fn atmosphere_limits_reaction_and_recovers_with_fresh_air() {
        let i = cell(Vec3::new(0., 0.3, 0.));
        let mut flow = Flow::new();
        let mut rates = Vec::new();
        for air in [0., 0.5, 1., 2.] {
            flow.oxygen = air;
            flow.gas[i] = Gas {
                q: Vec4::new(0.8, 1.2, 0., 0.),
                ..Gas::default()
            };
            flow.advance(0.);
            let parcel = flow.gas[i];
            rates.push(parcel.v.w);
            assert!((0.0..=air).contains(&parcel.q.w));
        }
        assert_eq!(rates[0], 0.);
        assert!(rates.windows(2).all(|pair| pair[0] < pair[1]));
    }

    #[test]
    fn strong_wind_can_reverse_without_crossing_wood() {
        let mut flow = Flow::new();
        let i = cell(Vec3::new(0., 0.65, 0.));
        for sign in [1., -1.] {
            for _ in 0..48 {
                flow.advance(sign * 6.);
            }
            assert!(flow.gas[i].v.x * sign > 1.8, "{:?}", flow.gas[i].v);
        }
        // Trace across a one-cell obstacle between the midpoint and destination.
        flow.solid[i - 1] = true;
        flow.gas[i - 5].q.z = 1.;
        flow.gas[i].v = Vec4::X * (5. * DX / DT);
        flow.advance(6.);
        assert_eq!(flow.gas[i].q.z, 0.);
        assert!(flow.gas.iter().all(|g| g.v.is_finite() && g.q.is_finite()));
    }
}
