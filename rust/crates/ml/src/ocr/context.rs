use crate::inference::{BackendSession, NamedInput, SessionRunResult};

#[derive(Clone)]
pub(super) struct SharedValues(std::sync::Arc<Vec<f32>>);

impl std::ops::Deref for SharedValues {
    type Target = Vec<f32>;
    fn deref(&self) -> &Self::Target {
        &self.0
    }
}

impl std::ops::DerefMut for SharedValues {
    fn deref_mut(&mut self) -> &mut Self::Target {
        std::sync::Arc::make_mut(&mut self.0)
    }
}

#[derive(Clone)]
pub(super) struct Input {
    pub name: String,
    pub shape: Vec<i64>,
    pub values: SharedValues,
}

impl Input {
    pub fn zeros(name: impl Into<String>, shape: &[usize]) -> Self {
        Self {
            name: name.into(),
            shape: shape.iter().map(|&v| v as i64).collect(),
            values: SharedValues(std::sync::Arc::new(vec![0.0; shape.iter().product()])),
        }
    }
}

pub(super) fn infer(
    session: &mut impl BackendSession,
    inputs: &[Input],
) -> SessionRunResult<(Vec<i64>, Vec<f32>)> {
    let named: Vec<NamedInput<'_>> = inputs
        .iter()
        .map(|input| {
            if input.name.starts_with("path_") {
                NamedInput::bool_scalar(&input.name, &input.shape, input.values[0] != 0.0)
            } else {
                NamedInput::f32(&input.name, &input.shape, &input.values)
            }
        })
        .collect();
    session.run_named_f32(&named)
}

pub(super) fn detector(raw: &[f32], height: usize, width: usize) -> Vec<Input> {
    let side = 960;
    let mut image = Input::zeros("x", &[1, 3, side, side]);
    for channel in 0..3 {
        for y in 0..height {
            let source = (channel * height + y) * width;
            let target = (channel * side + y) * side;
            image.values[target..target + width].copy_from_slice(&raw[source..source + width]);
        }
    }
    detector_paths(image, height, width)
}

fn detector_auxiliary(index: usize, height: usize, width: usize, h: usize, w: usize) -> Vec<Input> {
    let mut inputs = Vec::new();
    for scale in [1, 2, 4, 8, 16, 32] {
        let mh = h / scale;
        let mw = w / scale;
        let mut mask = Input::zeros(format!("p{index}_mask_{mh}_{mw}"), &[1, 1, mh, mw]);
        for y in 0..height / scale {
            mask.values[y * mw..y * mw + width / scale].fill(1.0);
        }
        inputs.push(mask);
        if scale >= 4 {
            let mut value = Input::zeros(format!("p{index}_pool_scale_{mh}_{mw}"), &[1, 1, 1, 1]);
            value.values[0] = if height > 0 && width > 0 {
                (h * w) as f32 / (height * width) as f32
            } else {
                1.0
            };
            inputs.push(value);
        }
    }
    inputs
}

fn detector_paths(image: Input, height: usize, width: usize) -> Vec<Input> {
    static UNUSED: std::sync::OnceLock<Vec<Vec<Input>>> = std::sync::OnceLock::new();
    let shapes = &[(960, 480), (480, 960), (960, 704), (704, 960), (960, 960)];
    let unused = UNUSED.get_or_init(|| {
        shapes
            .iter()
            .enumerate()
            .map(|(i, &(h, w))| detector_auxiliary(i, 0, 0, h, w))
            .collect()
    });
    let selected = shapes
        .iter()
        .position(|&(h, w)| height <= h && width <= w)
        .unwrap_or(shapes.len() - 1);
    let mut inputs = vec![image];
    for (index, &(h, w)) in shapes.iter().enumerate() {
        inputs.extend(if index == selected {
            detector_auxiliary(index, height, width, h, w)
        } else {
            unused[index].clone()
        });
        if index < shapes.len() - 1 {
            let mut flag = Input::zeros(format!("path_{index}"), &[]);
            flag.values[0] = if selected == index { 1.0 } else { 0.0 };
            inputs.push(flag);
        }
    }
    inputs
}

#[cfg(test)]
mod tests {
    use super::*;

    fn input<'a>(inputs: &'a [Input], name: &str) -> &'a Input {
        inputs.iter().find(|input| input.name == name).unwrap()
    }

    #[test]
    fn detector_masks_preserve_area_at_every_scale_and_choose_the_smallest_path() {
        for (height, width, path) in [
            (32, 32, 0),
            (960, 480, 0),
            (448, 960, 1),
            (960, 672, 2),
            (704, 960, 3),
            (960, 736, 4),
        ] {
            let raw = vec![0.5; 3 * height * width];
            let inputs = detector(&raw, height, width);
            let image = input(&inputs, "x");
            assert_eq!(image.shape, [1, 3, 960, 960]);
            for channel in 0..3 {
                for row in 0..960 {
                    let pixels =
                        &image.values[(channel * 960 + row) * 960..(channel * 960 + row + 1) * 960];
                    if row < height {
                        assert!(pixels[..width].iter().all(|&v| v == 0.5));
                        assert!(pixels[width..].iter().all(|&v| v == 0.0));
                    } else {
                        assert!(pixels.iter().all(|&v| v == 0.0));
                    }
                }
            }
            for index in 0..4 {
                assert_eq!(
                    input(&inputs, &format!("path_{index}")).values[0],
                    f32::from(index == path)
                );
            }
            let prefix = format!("p{path}_mask_");
            for mask in inputs
                .iter()
                .filter(|input| input.name.starts_with(&prefix))
            {
                let scale = match path {
                    1 => 480,
                    3 => 704,
                    _ => 960,
                } / mask.shape[2] as usize;
                let active = height / scale * (width / scale);
                assert_eq!(mask.values.iter().filter(|&&v| v == 1.0).count(), active);
                let scale_name = mask.name.replace("mask", "pool_scale");
                if let Some(pool_scale) = inputs.iter().find(|input| input.name == scale_name) {
                    assert!(
                        (pool_scale.values[0] * active as f32 / mask.values.len() as f32 - 1.0)
                            .abs()
                            < 1e-6
                    );
                }
            }
        }
    }
}
