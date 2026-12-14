//! Solver regressions. Run with `cargo test --release` for the full 3D grid.
use crate::flow::*;
use crate::fuel::*;
use glam::{Vec3, Vec4};

fn step(pile: &mut Pile, flow: &mut Flow) {
    // Accelerate wood evolution independently of gas and contact timesteps
    // so the suite can follow a full burn through to cold ash.
    pile.advance(flow, 12.0);
    flow.advance(0.16);
}

#[test]
fn a_breeze_ventilates_the_smoky_center_of_the_default_stack() {
    // Average over the flicker cycle. Compare the air between the logs with
    // the rim at the same height, excluding solid wood from both samples.
    fn sample(wind: f32) -> [Vec4; 2] {
        let mut pile = Pile::small(0.18);
        let mut flow = Flow::new();
        let mut samples = [Vec4::ZERO; 2];
        for tick in 0..144 {
            pile.advance(&mut flow, crate::WOOD_RATE);
            flow.advance(wind);
            if tick < 36 || tick % 4 != 0 {
                continue;
            }
            for (i, g) in flow.gas.iter().enumerate() {
                let p = pos(i);
                let r = p.with_y(0.).length();
                if flow.solid[i] || !(0.02..0.21).contains(&p.y) || r > 0.21 {
                    continue;
                }
                samples[usize::from(r > 0.092)] += Vec4::new(1. - g.q.w, g.q.z, g.v.w, 1.);
            }
        }
        samples.map(|sum| sum / sum.w)
    }
    let [center, rim] = sample(0.);
    let [breeze, _] = sample(2.);
    // Even in still air the open gaps should feed some of the reaction.
    assert!(center.x > 0.10 && center.z > 0.04, "{center:?}");
    assert!(
        center.x < 0.5 * rim.x && center.y > 2. * rim.y,
        "{center:?} {rim:?}"
    );
    assert!(
        breeze.x > center.x && breeze.z > center.z,
        "{breeze:?} {center:?}"
    );
}

#[test]
fn flames_stay_close_to_the_burning_logs() {
    // Measure the orange front above the moving stack, before the shader
    // adds sub-grid turbulence. Sample past ignition into the main burn.
    fn sample(pile: &mut Pile, wind: f32) -> (f32, f32) {
        let mut flow = Flow::new();
        let mut height = 0.;
        let mut smoke = 0.;
        let mut samples = 0.;
        for tick in 1..=270 {
            pile.advance(&mut flow, if tick <= 24 { crate::WOOD_RATE } else { 12. });
            flow.advance(wind);
            if tick < 90 || tick % 6 != 0 {
                continue;
            }
            let top = pile
                .logs
                .iter()
                .map(|l| l.base.y + l.r + 0.5 * l.length * l.axis.y.abs())
                .fold(0., f32::max);
            let mut tip = 0_f32;
            for (i, gas) in flow.gas.iter().enumerate() {
                smoke += gas.q.z;
                // Lower edge of the shader's orange sheet (0.50 ± 0.038).
                let sheet = 0.59 * gas.flame_mixture() + 0.53 * gas.v.w;
                if gas.v.w > 0.08 && sheet > 0.46 {
                    tip = tip.max(pos(i).y);
                }
            }
            height += tip - top;
            samples += 1.;
        }
        (height / samples / 0.0254, smoke / samples)
    }

    // Three foot-long logs over the kindling. Cold wood at the stones
    // should warm up without joining the fire.
    let mut pile = Pile::small(0.18);
    pile.logs.truncate(7);
    let rim = [-0.365, 0.365].map(|z| {
        let id = pile.add_log(0.305, 0.18);
        assert!(pile.move_log(id, 0., z, 0.));
        id
    });
    let (inches, smoke) = sample(&mut pile, 0.18);
    assert!((4.0..8.0).contains(&inches), "{inches} inches");
    assert!(smoke < 350., "smoke load {smoke}");
    for id in rim {
        let log = pile.logs.iter().find(|l| l.id == id).unwrap();
        assert!(log.patches.iter().all(|p| p.wood == 1.));
    }
    let (fanned, _) = sample(&mut Pile::small(0.18), 2.);
    assert!(
        fanned > inches && fanned < 13.,
        "{inches} vs {fanned} inches"
    );
}

// Compare only logs that begin with no glowing kindling. Use actual loss of
// wood to mark sustained pyrolysis, rather than a single hot temperature sample.
fn spread(moisture: f32) -> (Vec<usize>, f32, f32) {
    let mut pile = Pile::new(moisture);
    let mut flow = Flow::new();
    let fresh: Vec<_> = (0..pile.logs.len())
        .filter(|&j| pile.logs[j].patches.iter().all(|p| p.wood == 1.0))
        .collect();
    assert!(!fresh.is_empty());
    let mut onset = vec![0; fresh.len()];
    let mut steam = 0.0;
    let mut smoke = 0.0;
    for tick in 1..=96 {
        step(&mut pile, &mut flow);
        if tick <= 36 {
            steam += pile.steam;
            smoke += flow.gas.iter().map(|g| g.q.z).sum::<f32>();
        }
        for (&index, time) in fresh.iter().zip(&mut onset) {
            let patches = &pile.logs[index].patches;
            if *time == 0 && patches.iter().any(|p| p.wood < 0.995) {
                assert!(
                    patches.iter().any(|p| p.wood > 0.999),
                    "whole log lit uniformly"
                );
                *time = tick;
            }
        }
    }
    assert!(onset.iter().all(|&t| t > 1), "ignition ticks: {onset:?}");
    (onset, steam, smoke)
}

#[test]
fn damp_logs_steam_and_ignite_later() {
    let (dry, dry_steam, dry_smoke) = spread(0.0);
    let (wet, wet_steam, wet_smoke) = spread(0.55);
    assert_eq!(dry.len(), wet.len());
    assert!(
        dry.iter().zip(&wet).all(|(d, w)| d < w),
        "{dry:?} vs {wet:?}"
    );
    assert!(wet_steam > dry_steam && wet_smoke > dry_smoke);
}

#[test]
fn smoke_rises_and_drifts_with_the_wind() {
    let source = Vec3::new(0.0, 0.56, 0.0);
    for direction in [-1.0, 1.0] {
        let mut flow = Flow::new();
        // An isolated puff removes any bias from the asymmetric stack of logs.
        for (i, gas) in flow.gas.iter_mut().enumerate() {
            if pos(i).distance(source) < 0.095 {
                gas.q = Vec4::new(0.4, 0.0, 0.7, 0.0);
            }
        }
        for _ in 0..20 {
            flow.advance(direction * 1.4);
        }
        let mut sum = Vec4::ZERO;
        for (i, gas) in flow.gas.iter().enumerate() {
            sum += pos(i).extend(1.0) * gas.q.z;
        }
        assert!(sum.w > 0.0);
        let drift = sum.truncate() / sum.w - source;
        assert!(drift.x * direction > 3.0 * DX && drift.y > DX, "{drift:?}");
    }
}

#[test]
fn logs_exclude_gas_and_block_normal_flow() {
    let mut pile = Pile::new(0.16);
    let mut flow = Flow::new();
    for _ in 0..24 {
        step(&mut pile, &mut flow);
    }
    assert!(flow.light > 0.0);
    for log in &pile.logs {
        assert!(flow.solid[cell(log.base)]);
    }
    let mut atlas = vec![0u8; COUNT * 4];
    flow.pack(&mut atlas);
    for i in 0..COUNT {
        let gas = flow.gas[i];
        if flow.solid[i] {
            assert_eq!(gas.q, Vec4::ZERO);
            assert_eq!(gas.v, Vec4::ZERO);
            // The shader addresses Z slices as a grid of eight columns.
            let (x, y, z) = (i % W, i / W % H, i / SL);
            let offset = 4 * ((y + H * (z / 8)) * (8 * W) + x + W * (z % 8));
            assert_eq!(&atlas[offset..offset + 4], &[0; 4]);
        } else {
            for (stride, v) in [(1, gas.v.x), (W, gas.v.y), (SL, gas.v.z)] {
                if v > 0.0 {
                    assert!(!flow.solid[i + stride]);
                } else if v < 0.0 {
                    assert!(!flow.solid[i - stride]);
                }
            }
        }
    }
}

#[test]
fn kindling_burns_to_char_then_cools_to_ash() {
    let mut pile = Pile::new(0.16);
    // Use only the thin, already-lit sticks for a shorter full burn. This
    // still runs the real gas and solid timesteps through every phase.
    pile.logs
        .retain(|l| l.patches.iter().any(|p| p.charred > 0.0));
    assert!(!pile.logs.is_empty());
    let mut flow = Flow::new();
    let mut saw_fire = false;
    let mut saw_coals = false;
    for _ in 0..1600 {
        let ash = pile.ash;
        step(&mut pile, &mut flow);
        assert!(pile.ash >= ash);
        for p in pile.logs.iter().flat_map(|l| &l.patches) {
            assert!(p.t.is_finite() && p.wood >= 0.0 && p.water >= 0.0 && p.charred >= 0.0);
            // Ash is the fraction of original fuel oxidized through the
            // charcoal stage. Char is measured in dry mass, with a 22% yield.
            let inventory = p.wood + p.charred / 0.22 + p.ash;
            assert!((inventory - 1.0).abs() < 0.0001, "inventory {inventory}");
        }
        saw_fire |= flow.light > 100.0 && pile.fuel > 0.1;
        saw_coals |= saw_fire && pile.fuel < 0.01 && pile.embers > 0.03;
        if pile.ash > 0.95 && pile.peak < 100.0 {
            break;
        }
    }
    assert!(saw_fire && saw_coals);
    assert!(pile.ash > 0.95 && pile.peak < 100.0);
    assert!(pile.embers < 0.001 && flow.light < 0.01);
}

#[test]
fn gas_reaction_needs_heat_fuel_and_oxygen() {
    // Probe isolated cells before advection can mix them. q stores thermal
    // excess, fuel, smoke, and the fraction of local oxygen already used.
    let mut flow = Flow::new();
    let center = cell(Vec3::new(0.0, 0.4, 0.0));
    let hot = Vec4::new(0.7, 0.5, 0.0, 0.0);
    flow.gas[center].q = hot;
    flow.gas[center + 4].q = hot.with_x(0.0);
    flow.gas[center + 8].q = hot.with_y(0.0);
    flow.gas[center + 12].q = hot.with_w(1.0);
    flow.advance(0.0);
    let burning = flow.gas[center];
    assert!(burning.v.w > 0.0 && burning.q.x > hot.x);
    assert!(burning.q.y < hot.y && burning.q.w > 0.0);
    for offset in [4, 8, 12] {
        assert_eq!(flow.gas[center + offset].v.w, 0.0);
    }
}

#[test]
fn compact_stack_thins_splits_and_leaves_an_ash_bed() {
    let mut pile = Pile::small(0.18);
    assert!(pile.logs.iter().all(|l| l.length <= 0.32));
    let mut flow = Flow::new();
    let mut split = false;
    for _ in 0..1300 {
        step(&mut pile, &mut flow);
        split |= pile
            .logs
            .iter()
            .any(|l| l.half != 0 && l.length > 0.13 && (0.38..0.9).contains(&(l.r / l.radius)));
        if pile.logs.is_empty() {
            break;
        }
    }
    assert!(split, "a main log should break while still visibly intact");
    assert!(pile.ash > 0.95 && pile.embers < 0.001);
    assert!(pile.bed.height(Vec3::ZERO) > 0.005);
}

#[test]
fn a_charred_bridge_carries_itself_but_not_a_fresh_log() {
    use std::f32::consts::FRAC_PI_2;
    let mut pile = Pile::small(0.);
    pile.logs.clear();
    let mut flow = Flow::new();
    for x in [-0.125, 0.125] {
        let id = pile.add_log(0.305, 0.);
        assert!(pile.move_log(id, x, 0., FRAC_PI_2));
    }
    let bridge = pile.add_log(0.305, 0.);
    for p in &mut pile.logs.last_mut().unwrap().patches {
        p.charred = 0.22;
        p.wood = 0.;
    }
    pile.move_log(bridge, 0., 0., 0.);
    for _ in 0..20 {
        pile.advance(&mut flow, 1.);
    }
    assert_eq!(pile.logs.len(), 3);
    let length = pile.logs[2].length;
    let load = pile.add_log(0.305, 0.);
    pile.move_log(load, 0., 0., FRAC_PI_2);
    pile.advance(&mut flow, 1.);
    let parts: Vec<_> = pile.logs.iter().filter(|l| l.source == bridge).collect();
    assert_eq!(parts.len(), 2);
    assert_ne!(parts[0].id, parts[1].id);
    assert_eq!(parts[0].length + parts[1].length, length);
    assert!(
        parts
            .iter()
            .all(|l| l.patches.iter().all(|p| p.charred == 0.22))
    );
    let id = parts[0].id;
    assert!(pile.move_log(id, -0.3, 0., FRAC_PI_2));
    assert!(pile.remove_log(id));
    assert_eq!(pile.logs.iter().filter(|l| l.source == bridge).count(), 1);
}

#[test]
fn editing_a_live_fire_preserves_heat_and_ground_deposits() {
    let mut pile = Pile::small(0.18);
    let mut flow = Flow::new();
    for _ in 0..24 {
        step(&mut pile, &mut flow);
    }
    let wood = &pile.logs[2];
    let id = wood.id;
    let mut before = [0u8; N * 4];
    wood.pack(&mut before);
    let depth = pile.bed.height(Vec3::ZERO);
    assert!(depth > 0.);
    assert!(pile.move_log(id, 2., 0., 0.8));
    pile.settle(&mut flow);
    let moved = pile.logs.last().unwrap();
    assert_eq!(moved.id, id);
    assert!(moved.base.x > 0.25 && moved.base.x < 0.48);
    let mut after = [0u8; N * 4];
    moved.pack(&mut after);
    assert_eq!(before, after);
    assert!(pile.remove_log(id));
    assert!(!pile.remove_log(id));
    let fresh = pile.add_log(0.305, 0.5);
    assert_ne!(fresh, 0);
    assert!(
        pile.logs
            .last()
            .unwrap()
            .patches
            .iter()
            .all(|p| p.wood == 1. && p.t == 18. && p.water > 0.4)
    );
    assert_eq!(depth, pile.bed.height(Vec3::ZERO));
    for _ in 0..72 {
        step(&mut pile, &mut flow);
    }
    assert!(
        pile.logs
            .iter()
            .find(|l| l.id == fresh)
            .unwrap()
            .patches
            .iter()
            .any(|p| p.wood < 0.99)
    );
    while let Some(l) = pile.logs.last() {
        assert!(pile.remove_log(l.id));
    }
    step(&mut pile, &mut flow);
    assert!(pile.ash.is_finite() && pile.moisture.is_finite() && pile.glow_pos.is_finite());
    assert!(pile.bed.height(Vec3::ZERO) >= depth);
}

#[test]
fn flammability_changes_release_and_cutting_air_stops_oxidation() {
    let mut pile = Pile::small(0.18);
    let mut flow = Flow::new();
    pile.flammability = 0.25;
    step(&mut pile, &mut flow);
    let slow = pile.fuel;
    pile.flammability = 2.;
    step(&mut pile, &mut flow);
    assert!(pile.fuel > 4. * slow && slow > 0.);
    for _ in 0..40 {
        step(&mut pile, &mut flow);
    }
    let spent = pile.ash;
    assert!(flow.light > 1.);
    flow.oxygen = 0.;
    for _ in 0..240 {
        step(&mut pile, &mut flow);
    }
    assert!((spent - pile.ash).abs() < 1e-5);
    assert!(flow.light < 0.001 && pile.fuel < 0.001 && pile.peak < 350.);
}

#[test]
fn long_logs_slide_sideways_without_crossing_the_ring() {
    let mut pile = Pile::new(0.18);
    let id = pile
        .logs
        .iter()
        .max_by(|a, b| a.length.total_cmp(&b.length))
        .unwrap()
        .id;
    assert!(pile.move_log(id, 0., 0., 0.));
    let center = pile.logs.last().unwrap();
    assert!(center.base.is_finite() && center.base.x == 0. && center.base.z == 0.);
    assert!(pile.move_log(id, 0., 1., 0.));
    assert!(pile.logs.last().unwrap().base.z > 0.15);
    for yaw in [0., 0.38, 1.6, 2.9] {
        for (x, z) in [(2., 0.), (-1., 1.), (0., -1.)] {
            assert!(pile.move_log(id, x, z, yaw));
            let log = pile.logs.last().unwrap();
            let center = log.base.with_y(0.);
            let axis = log.axis.with_y(0.).normalize();
            let side = axis.cross(Vec3::Y);
            for end in [-0.5, 0.5] {
                let cut = center + axis * (log.length * end);
                assert!((cut + side * log.radius).length() <= 0.48001);
                assert!((cut - side * log.radius).length() <= 0.48001);
            }
        }
    }
}

#[test]
fn lit_kindling_restarts_a_cold_pit_without_erasing_ash() {
    let mut pile = Pile::small(0.);
    pile.logs.clear();
    let mut flow = Flow::new();
    pile.bed.deposit(Vec3::ZERO, 0.0005, 0.);
    for _ in 0..15 {
        pile.bed.advance(1.);
    }
    let depth = pile.bed.height(Vec3::ZERO);
    assert!(depth > 0.);
    let log = pile.add_log(0.305, 0.12);
    pile.settle(&mut flow);
    assert_eq!(pile.peak, 18.);
    let matchwood = pile.add_kindling();
    assert_ne!(log, matchwood);
    let mut lit = false;
    for _ in 0..90 {
        step(&mut pile, &mut flow);
        lit |= flow.light > 10.;
    }
    assert!(lit && pile.bed.height(Vec3::ZERO) >= depth);
    let fuel = pile.logs.iter().find(|l| l.id == log).unwrap();
    assert!(fuel.patches.iter().any(|p| p.wood < 0.99));
}
