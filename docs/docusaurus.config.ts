import type { Options, ThemeConfig } from '@docusaurus/preset-classic';
import type { Config } from '@docusaurus/types';
import { themes as prismThemes } from 'prism-react-renderer';

const config: Config = {
  baseUrl: '/',
  favicon: 'img/favicon.png',
  i18n: {
    defaultLocale: 'en',
    locales: ['en'],
  },
  onBrokenLinks: 'throw',
  onBrokenMarkdownLinks: 'warn',
  organizationName: 'mistweaverco',
  plugins: ['docusaurus-lunr-search'],
  presets: [
    [
      '@docusaurus/preset-classic',
      {
        docs: {
          editUrl: 'https://github.com/mistweaverco/kulala.nvim/blob/main/docs',
          sidebarPath: './sidebars.ts',
        },
        theme: {
          customCss: './src/css/custom.css',
        },
      } satisfies Options,
    ],
  ],
  projectName: 'kulala.nvim',
  tagline: 'A minimal 🤏 HTTP-client 🐼 interface 🖥️ for Neovim ❤️.',
  themeConfig: {
    docs: {
      sidebar: {
        autoCollapseCategories: true,
      },
    },
    footer: {
      copyright: `Copyright © ${new Date().getFullYear()} mistweaverco.`,
      links: [
        {
          items: [
            {
              label: 'Install',
              to: '/docs/getting-started/install',
            },
            {
              label: 'Usage',
              to: '/docs/usage',
            },
          ],
          title: 'Docs',
        },
        {
          items: [
            {
              href: 'https://discord.gg/QyVQmfY4Rt',
              label: 'Discord',
            },
          ],
          title: 'Community',
        },
        {
          items: [
            {
              href: 'https://github.com/mistweaverco/kulala.nvim',
              label: 'GitHub',
            },
          ],
          title: 'More',
        },
      ],
      style: 'dark',
    },
    image: 'img/kulala-social-card.png',
    navbar: {
      items: [
        {
          label: 'Configuration',
          position: 'left',
          to: '/docs/getting-started/configuration-options',
        },
        {
          label: 'Usage',
          position: 'left',
          to: '/docs/usage',
        },
        {
          label: 'Scripts',
          position: 'left',
          to: '/docs/scripts/overview',
        },
        {
          href: 'https://github.com/mistweaverco/kulala.nvim',
          label: 'GitHub',
          position: 'right',
        },
      ],
      logo: {
        alt: 'Kulala.nvim Logo',
        src: 'img/logo.svg',
      },
      title: 'Kulala.nvim',
    },
    prism: {
      additionalLanguages: ['lua', 'http', 'json'],
      darkTheme: prismThemes.dracula,
      theme: prismThemes.github,
    },
  } satisfies ThemeConfig,
  title: 'Kulala.nvim',
  url: 'https://kulala.mwco.app',
};

export default config;
