import { createRoot } from 'react-dom/client';
import './styles/global.css';
import './styles/app.css';
import './styles/views.css';
import { App } from './App';

createRoot(document.getElementById('root')!).render(<App />);
