use godot::prelude::*;
mod ash;
mod flow;
mod fuel;
mod picking;
use flow::*;
use fuel::*;
// Accelerate only material changes with the fuel slider. One second of
// surface kinetics spans four seconds of airflow and rigid body motion.
const WOOD_RATE: f32 = 0.25;
struct Cinder;
#[gdextension]
unsafe impl ExtensionLibrary for Cinder {}

#[derive(GodotClass)]
#[class(base=RefCounted)]
struct Hearth {
    pile: Pile,
    flow: Flow,
    base: Base<RefCounted>,
}
#[godot_api]
impl IRefCounted for Hearth {
    fn init(base: Base<RefCounted>) -> Self {
        Self {
            pile: Pile::small(0.18),
            flow: Flow::new(),
            base,
        }
    }
}
#[godot_api]
impl Hearth {
    #[func]
    fn reset(&mut self, wet: f32, small: bool) {
        let wet = wet.clamp(0., 0.6);
        self.pile = if small {
            Pile::small(wet)
        } else {
            Pile::new(wet)
        };
        self.flow = Flow::new();
        self.pile.settle(&mut self.flow);
    }
    #[func]
    fn tick(&mut self, wind: f32, speed: f32, oxygen_percent: f32, flammability: f32) -> f32 {
        self.flow.oxygen = oxygen_percent.clamp(0., 42.) / 21.;
        self.pile.flammability = flammability.clamp(0.25, 2.);
        self.pile
            .advance(&mut self.flow, WOOD_RATE * speed.clamp(0.1, 12.));
        self.flow.advance(wind.clamp(-6., 6.));
        self.flow.wind
    }
    #[func]
    fn add_log(&mut self, length: f32, wet: f32, kindling: bool) -> u32 {
        let id = if kindling {
            self.pile.add_kindling()
        } else {
            self.pile.add_log(length, wet)
        };
        if id != 0 {
            self.pile.settle(&mut self.flow);
        }
        id
    }
    #[func]
    fn move_log(&mut self, id: u32, x: f32, z: f32, yaw: f32) {
        if self.pile.move_log(id, x, z, yaw) {
            self.pile.settle(&mut self.flow);
        }
    }
    #[func]
    fn remove_log(&mut self, id: u32) {
        if self.pile.remove_log(id) {
            self.pile.settle(&mut self.flow);
        }
    }
    #[func]
    fn pick_log(&self, origin: Vector3, direction: Vector3, tolerance: f32) -> u32 {
        let eye = glam::Vec3::new(origin.x, origin.y, origin.z);
        let ray = glam::Vec3::new(direction.x, direction.y, direction.z);
        picking::pick(&self.pile.logs, eye, ray, tolerance)
    }
    #[func]
    fn bed(&self) -> PackedByteArray {
        let mut a = PackedByteArray::new();
        a.resize(ash::BYTES);
        self.pile.bed.pack(a.as_mut_slice());
        a
    }
    #[func]
    fn turbulence(&self) -> PackedByteArray {
        let mut a = PackedByteArray::new();
        a.resize(64 * 64 * 64 * 4);
        noise_tile(a.as_mut_slice());
        a
    }
    #[func]
    fn volume(&self) -> PackedByteArray {
        let mut a = PackedByteArray::new();
        a.resize(COUNT * 4);
        self.flow.pack(a.as_mut_slice());
        a
    }
    #[func]
    fn surface(&self, index: i32) -> PackedByteArray {
        let mut a = PackedByteArray::new();
        a.resize(N * 4);
        if let Some(l) = self.pile.logs.get(index as usize) {
            l.pack(a.as_mut_slice());
        }
        a
    }
    #[func]
    fn logs(&self) -> PackedFloat32Array {
        // Keep this record in sync with Timber.sync() in wood/log.gd.
        let mut data = Vec::with_capacity(36 * self.pile.logs.len());
        for l in &self.pile.logs {
            data.extend([
                l.base.x,
                l.base.y,
                l.base.z,
                (-l.axis.z).atan2(l.axis.x),
                l.length,
                l.radius,
                l.r / l.radius,
                l.axis.y.asin(),
                l.id as f32,
                l.source as f32,
                l.half as f32,
            ]);
            data.extend(l.profile.iter().map(|r| r / l.r.max(0.0001)));
            data.push(l.roll);
        }
        PackedFloat32Array::from(data.as_slice())
    }
    #[func]
    fn stats(&self) -> PackedFloat32Array {
        let p = &self.pile;
        let f = &self.flow;
        PackedFloat32Array::from(
            &[
                p.peak,
                p.moisture,
                p.fuel,
                p.embers,
                p.steam,
                p.ash,
                f.light,
                f.center.x,
                f.center.y,
                f.center.z,
                p.glow_pos.x,
                p.glow_pos.y,
                p.glow_pos.z,
                f.wind,
                f.t,
                p.bed.peak_depth(),
            ][..],
        )
    }
    #[func]
    fn blocked(&self, point: Vector3) -> bool {
        self.flow.solid[cell(glam::Vec3::new(point.x, point.y, point.z))]
    }
    #[func]
    fn velocity(&self, point: Vector3) -> Vector3 {
        let v = self.flow.gas[cell(glam::Vec3::new(point.x, point.y, point.z))].v;
        Vector3::new(v.x, v.y, v.z)
    }
}

#[cfg(test)]
mod validation;
