import 'dotenv/config';
import express from 'express';
import multer from 'multer';
import { GoogleGenAI } from '@google/genai';
import { validateAnalysisData } from './nutrition_validation.js';

const app = express();
const port = Number(process.env.PORT || 3000);

if (!process.env.GEMINI_API_KEY) {
  console.error('Chưa cấu hình GEMINI_API_KEY trong file .env');
  process.exit(1);
}

const ai = new GoogleGenAI({
  apiKey: process.env.GEMINI_API_KEY,
});

const MAX_FILE_SIZE = 8 * 1024 * 1024;
const MAX_PORTION_GRAMS = 10000;
const MAX_CALORIES = 100000;
const MAX_MACRO_GRAMS = 10000;

const allowedMimeTypes = new Set([
  'image/jpeg',
  'image/png',
  'image/webp',
  'image/heic',
  'image/heif',
]);

const mimeByExtension = {
  jpg: 'image/jpeg',
  jpeg: 'image/jpeg',
  png: 'image/png',
  webp: 'image/webp',
  heic: 'image/heic',
  heif: 'image/heif',
};

const upload = multer({
  storage: multer.memoryStorage(),
  limits: {
    fileSize: MAX_FILE_SIZE,
    files: 1,
  },
});

// Flutter Web thường chọn cổng localhost động khi chạy debug.
// FRONTEND_ORIGINS có thể giới hạn origin khi triển khai thật.
const configuredOrigins = (process.env.FRONTEND_ORIGINS || '')
  .split(',')
  .map((origin) => origin.trim())
  .filter(Boolean);

app.use((req, res, next) => {
  const origin = req.get('Origin');

  const isLocalFlutterOrigin = Boolean(
    origin &&
      /^https?:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(origin),
  );

  const allowAnyOrigin = configuredOrigins.includes('*');
  const isConfiguredOrigin = origin && configuredOrigins.includes(origin);

  if (
    origin &&
    (allowAnyOrigin || isConfiguredOrigin || isLocalFlutterOrigin)
  ) {
    res.setHeader(
      'Access-Control-Allow-Origin',
      allowAnyOrigin ? '*' : origin,
    );
    res.setHeader('Vary', 'Origin');
    res.setHeader(
      'Access-Control-Allow-Methods',
      'GET, POST, OPTIONS',
    );
    res.setHeader(
      'Access-Control-Allow-Headers',
      'Content-Type',
    );
  }

  if (req.method === 'OPTIONS') {
    return res.sendStatus(204);
  }

  next();
});

const schema = {
  type: 'object',
  properties: {
    foods: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          name: {
            type: 'string',
          },
          portion_grams: {
            type: 'number',
          },
          calories_kcal: {
            type: 'number',
          },
          protein_g: {
            type: 'number',
          },
          carbs_g: {
            type: 'number',
          },
          fat_g: {
            type: 'number',
          },
        },
        required: [
          'name',
          'portion_grams',
          'calories_kcal',
          'protein_g',
          'carbs_g',
          'fat_g',
        ],
      },
    },
    note: {
      type: 'string',
    },
  },
  required: ['foods', 'note'],
};

app.get('/', (req, res) => {
  res.json({
    message: 'Health App Food AI API is running',
  });
});

app.post(
  '/analyze-food',
  upload.single('image'),
  async (req, res) => {
    try {
      if (!req.file) {
        return res.status(400).json({
          error: 'Vui lòng gửi ảnh món ăn.',
        });
      }

      const extension = req.file.originalname
        .toLowerCase()
        .split('.')
        .pop();

      const mimeType = allowedMimeTypes.has(req.file.mimetype)
        ? req.file.mimetype
        : mimeByExtension[extension];

      if (!mimeType || !allowedMimeTypes.has(mimeType)) {
        return res.status(400).json({
          error:
            'Ảnh không được hỗ trợ. Hãy chọn JPG, PNG, WebP, HEIC hoặc HEIF.',
        });
      }

      const prompt = [
        'Bạn là trợ lý ước tính dinh dưỡng từ ảnh món ăn.',
        'Trả về đúng JSON schema, các giá trị dinh dưỡng phải là number.',
        'Nhận diện từng món ăn nhìn thấy rõ; không tự thêm món không có trong ảnh.',
        'Ước tính khối lượng phần ăn được bằng gram và calo, protein, carbohydrate, chất béo.',
        'Không được bỏ thiếu trường bắt buộc; không dùng null hoặc chuỗi cho trường số.',
        'Mọi giá trị phải hữu hạn và không âm; portion_grams phải lớn hơn 0.',
        `portion_grams không vượt quá ${MAX_PORTION_GRAMS}; calories_kcal không vượt quá ${MAX_CALORIES}.`,
        `protein_g, carbs_g và fat_g không vượt quá ${MAX_MACRO_GRAMS}.`,
        'Không khẳng định kết quả chính xác tuyệt đối vì chỉ ước tính từ ảnh.',
        'Nếu không nhận diện được món ăn, trả foods là mảng rỗng và ghi lý do trong note.',
      ].join(' ');

      const result = await ai.models.generateContent({
        model: 'gemini-3.5-flash-lite',
        contents: [
          {
            role: 'user',
            parts: [
              {
                text: prompt,
              },
              {
                inlineData: {
                  mimeType,
                  data: req.file.buffer.toString('base64'),
                },
              },
            ],
          },
        ],
        config: {
          responseMimeType: 'application/json',
          responseJsonSchema: schema,
        },
      });

      if (!result.text) {
        return res.status(502).json({
          error: 'AI không trả về kết quả.',
        });
      }

      let decoded;

      try {
        decoded = JSON.parse(result.text);
      } catch (error) {
        console.error('JSON Gemini không hợp lệ:', error);

        return res.status(502).json({
          error: 'AI trả về dữ liệu JSON không hợp lệ.',
        });
      }

      let validated;

      try {
        validated = validateAnalysisData(decoded);
      } catch (error) {
        console.error(
          'Dữ liệu Gemini không hợp lệ:',
          error.message,
        );

        return res.status(502).json({
          error: error.message,
        });
      }

      return res.status(200).json(validated);
    } catch (error) {
      console.error('Lỗi Gemini:', error);

      const status = Number(
        error.status ?? error.statusCode,
      );

      if (status === 429) {
        return res.status(429).json({
          error:
            'Gemini đã báo vượt hạn mức API. Hãy kiểm tra quota của project.',
        });
      }

      if (status === 503) {
        return res.status(503).json({
          error: 'Gemini đang quá tải. Vui lòng thử lại sau.',
        });
      }

      return res.status(500).json({
        error:
          'Không thể phân tích ảnh. Hãy kiểm tra API key và cấu hình Gemini.',
      });
    }
  },
);

app.use((error, req, res, next) => {
  if (error instanceof multer.MulterError) {
    const status =
      error.code === 'LIMIT_FILE_SIZE' ? 413 : 400;

    return res.status(status).json({
      error:
        error.code === 'LIMIT_FILE_SIZE'
          ? 'Ảnh quá lớn. Vui lòng chọn ảnh dưới 8 MB.'
          : 'Không thể tải ảnh lên.',
    });
  }

  console.error('Lỗi máy chủ:', error);

  return res.status(500).json({
    error: 'Máy chủ gặp lỗi.',
  });
});

app.listen(port, '0.0.0.0', () => {
  console.log(`Food AI API đang chạy tại cổng ${port}`);
});