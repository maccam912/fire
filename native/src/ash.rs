//! A ground-fixed layer of loose ash and incandescent crumbs, independent of
//! wood identities. Units are metres, with a loose-volume yield for display.
use glam::Vec3;

const SIDE: usize = 96;
const DX: f32 = 1.2 / SIDE as f32;
const MAX_HEIGHT: f32 = 0.16;
const YIELD: f32 = 0.18;
const SLOPE: f32 = 0.58;
pub const BYTES: usize = SIDE * SIDE * 2;

#[derive(Clone, Copy, Default)]
struct Column {
    depth: f32,
    hot: f32, // Equivalent depth of still-glowing material.
}

pub struct AshBed {
    cells: Vec<Column>,
}

fn grid(x: f32) -> f32 {
    x / DX + (SIDE - 1) as f32 * 0.5
}

// Spread a sub-cell landing over a small footprint. Interpolating two
// binomial kernels keeps both total volume and the deposit centroid intact.
fn footprint(x: f32) -> (usize, [f32; 6]) {
    let u = grid(x).clamp(2., (SIDE - 4) as f32);
    let t = u.fract();
    let w = [0., 1., 4., 6., 4., 1., 0.];
    let weights = std::array::from_fn(|i| (w[i + 1] * (1. - t) + w[i] * t) / 16.);
    (u as usize - 2, weights)
}

impl AshBed {
    pub fn new() -> Self {
        Self {
            cells: vec![Column::default(); SIDE * SIDE],
        }
    }

    pub fn deposit(&mut self, point: Vec3, wood_volume: f32, heat: f32) {
        if wood_volume <= 0. {
            return;
        }
        let (x, wx) = footprint(point.x);
        let (z, wz) = footprint(point.z);
        let depth = wood_volume * (YIELD / (DX * DX));
        for (j, v) in wz.into_iter().enumerate() {
            let start = (z + j) * SIDE + x;
            for (cell, u) in self.cells[start..start + 6].iter_mut().zip(wx) {
                let amount = depth * u * v;
                cell.depth += amount;
                cell.hot += heat * amount;
            }
        }
    }

    pub fn advance(&mut self, dt: f32) {
        let cooling = (-dt / 18.).exp();
        for cell in &mut self.cells {
            cell.hot *= cooling;
            // Compact deep deposits on repeated refuelling.
            cell.depth = cell.depth.min(MAX_HEIGHT);
        }
        // Loose ash rolls down steep faces, taking its heat with it. Once
        // below the angle of repose the mound stays put even after cooling.
        for i in 0..self.cells.len() {
            if self.cells[i].depth < SLOPE * DX {
                continue;
            }
            let x = i % SIDE;
            let edges = [
                if x > 0 { i - 1 } else { i },
                if x + 1 < SIDE { i + 1 } else { i },
                if i >= SIDE { i - SIDE } else { i },
                if i + SIDE < self.cells.len() {
                    i + SIDE
                } else {
                    i
                },
            ];
            for j in edges {
                let excess = self.cells[i].depth - self.cells[j].depth - SLOPE * DX;
                if excess > 0. {
                    let amount = excess * 0.25;
                    let heat = self.cells[i].hot * (amount / self.cells[i].depth);
                    self.cells[i].depth -= amount;
                    self.cells[i].hot -= heat;
                    self.cells[j].depth += amount;
                    self.cells[j].hot += heat;
                }
            }
        }
    }

    pub fn height(&self, point: Vec3) -> f32 {
        let x = grid(point.x).clamp(0., (SIDE - 2) as f32);
        let z = grid(point.z).clamp(0., (SIDE - 2) as f32);
        let i = z as usize * SIDE + x as usize;
        let row =
            |k: usize| self.cells[k].depth * (1. - x.fract()) + self.cells[k + 1].depth * x.fract();
        row(i) * (1. - z.fract()) + row(i + SIDE) * z.fract()
    }

    pub fn peak_depth(&self) -> f32 {
        self.cells.iter().map(|c| c.depth).fold(0., f32::max)
    }

    // Linear RG8 texture. Square-root depth preserves sub-millimetre detail
    // in the first dusting. A few millimetres of hot coals saturate the glow.
    pub fn pack(&self, buf: &mut [u8]) {
        for (cell, px) in self.cells.iter().zip(buf.as_chunks_mut::<2>().0) {
            px[0] = ((cell.depth / MAX_HEIGHT).sqrt() * 255.).round() as u8;
            px[1] = (cell.hot / (0.001 + 0.75 * cell.hot) * 255.) as u8;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deposits_accumulate_in_place_then_cool_without_disappearing() {
        let mut bed = AshBed::new();
        let left = Vec3::new(-0.175, 0.2, 0.03);
        let right = Vec3::new(0.2, 0.1, 0.);
        assert_eq!(bed.height(left), 0.);
        bed.deposit(left, 0.0001, 1.);
        bed.advance(0.1);
        let first = bed.height(left);
        assert!(first > 0.);
        assert!(bed.peak_depth() >= first);
        for _ in 0..8 {
            bed.deposit(left, 0.0001, 1.);
            bed.advance(0.1);
        }
        assert!(bed.height(left) > first * 2.);
        assert_eq!(bed.height(right), 0.);
        let mut tex = vec![0; BYTES];
        bed.pack(&mut tex);
        assert!(tex.as_chunks::<2>().0.iter().any(|px| px[1] > 100));
        bed.deposit(right, 0.0001, 0.5);
        for _ in 0..180 {
            bed.advance(1.);
        }
        bed.pack(&mut tex);
        assert!(tex.as_chunks::<2>().0.iter().all(|px| px[1] == 0));
        assert!(bed.height(left) > first && bed.height(right) > 0.);
        let volume = bed.cells.iter().map(|p| p.depth * DX * DX).sum::<f32>();
        assert!((volume - 0.001 * YIELD).abs() < 1e-8);
        let cooled = bed.height(left);
        bed.advance(60.);
        assert!((bed.height(left) - cooled).abs() < 1e-6);
    }

    #[test]
    fn steep_mounds_spread_without_wrapping_across_the_pit() {
        let mut bed = AshBed::new();
        let edge = Vec3::new(0.55, 0., -0.55);
        for _ in 0..100 {
            bed.deposit(edge, 0.0005, 1.);
            bed.advance(0.2);
        }
        assert!(bed.height(edge) <= MAX_HEIGHT);
        assert!(bed.height(edge - 0.08 * Vec3::X) > 0.);
        assert_eq!(bed.height(edge.with_x(-0.55)), 0.);
        assert_eq!(bed.height(edge.with_z(0.55)), 0.);
    }
}
